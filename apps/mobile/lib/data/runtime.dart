import 'dart:io';

import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:notes_protocol/notes_protocol.dart';
import 'package:notes_store/notes_store.dart';
import 'package:path_provider/path_provider.dart';
import 'account_transport.dart';
import 'collaborative_write.dart';

final runtimeProvider = Provider<AppRuntime>(
  (ref) => throw StateError('runtime_missing'),
);
final accountsProvider = StreamProvider(
  (ref) => ref.watch(runtimeProvider).database.watchAccounts(),
);
final notesProvider = StreamProvider.family<List<LocalNote>, String>(
  (ref, accountId) => ref.watch(runtimeProvider).database.watchNotes(accountId),
);

final class SecureVault implements CredentialVault {
  const SecureVault();
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accountName: 'com.nkshub.nextcloudnotes.credentials',
      usesDataProtectionKeychain: false,
    ),
  );

  // A fresh installation must not unlock the system keyring on first launch.
  // These empty files index only this installation's randomly generated IDs.
  Future<Directory> _index() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/vault-refs');

  Future<File> _entry(String reference) async {
    if (!RegExp(r'^ownnotes\.account\.[a-zA-Z0-9-]+$').hasMatch(reference)) {
      throw ArgumentError.value(reference, 'reference');
    }
    return File('${(await _index()).path}/$reference');
  }

  @override
  Future<void> write(String reference, String password) async {
    if (Platform.isLinux || Platform.isMacOS) {
      await (await _entry(reference)).create(recursive: true);
    }
    await _storage.write(key: reference, value: password);
  }

  @override
  Future<String?> read(String reference) => _storage.read(key: reference);
  @override
  Future<void> delete(String reference) async {
    await _storage.delete(key: reference);
    if (Platform.isLinux || Platform.isMacOS) {
      final marker = await _entry(reference);
      if (await marker.exists()) await marker.delete();
    }
  }

  @override
  Future<Set<String>> references() async {
    if (!Platform.isLinux && !Platform.isMacOS) {
      return (await _storage.readAll()).keys.toSet();
    }
    final index = await _index();
    if (!await index.exists()) return {};
    return {
      await for (final entry in index.list(followLinks: false))
        if (entry is File) entry.uri.pathSegments.last,
    };
  }
}

final class AppRuntime {
  /// [serverChecks] adds the Notes settings check before each pull and the
  /// shared-with-me listing; tests with a fake server leave them off.
  AppRuntime(
    this.database,
    this.vault, {
    http.Client Function()? transport,
    bool serverChecks = false,
    http.Client Function(http.Client)? decorateTransport,
    // Public injection names stay separate from their private fields.
    // ignore: prefer_initializing_formals
  }) : _transport = transport,
       // ignore: prefer_initializing_formals
       _decorateTransport = decorateTransport {
    accounts = AccountRepository(database, vault);
    sync = SyncCoordinator(
      database,
      clientFor,
      collaborativeWrite: serverChecks ? writeCollaboratively : null,
      sharingFor: serverChecks ? sharingFor : null,
      scopeFor: serverChecks
          ? (account) async => (await clientFor(account)).scope()
          : null,
    );
    attention = AttentionFeed(database);
  }

  /// The app and the background worker may run in one process; sharing the
  /// connection there lets the note list see the worker's writes at once.
  factory AppRuntime.production({
    http.Client Function()? transport,
    http.Client Function(http.Client)? decorateTransport,
  }) => AppRuntime(
    NotesDatabase(
      driftDatabase(
        name: 'ownnotes_candidate',
        native: DriftNativeOptions(
          shareAcrossIsolates: true,
          databaseDirectory:
              Platform.isWindows || Platform.isMacOS || Platform.isLinux
              ? getApplicationSupportDirectory
              : null,
        ),
      ),
    ),
    const SecureVault(),
    transport: transport,
    decorateTransport: decorateTransport,
    serverChecks: true,
  );
  final NotesDatabase database;
  final CredentialVault vault;
  late final AccountRepository accounts;
  late final SyncCoordinator sync;
  late final AttentionFeed attention;
  final http.Client Function()? _transport;
  final http.Client Function(http.Client)? _decorateTransport;

  http.Client createAccountTransport(Account account) {
    final client = _transport?.call() ?? AccountTransport(database, account.id);
    return _decorateTransport?.call(client) ?? client;
  }

  final _clients = <String, http.Client>{};
  Future<NotesClient> clientFor(Account account) async {
    final password = await vault.read(account.credentialRef);
    if (password == null) throw StateError('reauth_required');
    return NotesClient(
      base: ServerBase.parse(account.server),
      transport: _clients.putIfAbsent(
        account.id,
        () => createAccountTransport(account),
      ),
      loginName: account.loginName,
      appPassword: password,
    );
  }

  Future<SharingClient> sharingFor(Account account) async {
    final password = await vault.read(account.credentialRef);
    if (password == null) throw StateError('reauth_required');
    return SharingClient(
      base: ServerBase.parse(account.server),
      transport: _clients.putIfAbsent(
        account.id,
        () => createAccountTransport(account),
      ),
      loginName: account.loginName,
      appPassword: password,
    );
  }

  Future<void> initialize() async {
    final recovery = accounts.recover();
    if (Platform.isLinux && vault is SecureVault) {
      // An existing account may need a keyring prompt. Its cached notes can
      // open while the system waits for the user to unlock it.
      recovery.ignore();
    } else {
      await recovery;
    }
    await sync.recoverInterruptedWrites();
  }

  Future<void> close() async {
    for (final client in _clients.values) {
      client.close();
    }
    await database.close();
  }
}
