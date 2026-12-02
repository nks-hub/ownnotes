import 'dart:math';
import 'dart:typed_data';

import 'package:gg_quickjs/gg_quickjs.dart';

import 'src/bundle.g.dart';

/// The shared document cannot be represented in this Markdown editor.
final class UnsupportedCollabMarkdown implements Exception {
  const UnsupportedCollabMarkdown();
}

final class CollabDocument {
  CollabDocument._(this._runtime);

  /// When [state] is supplied it is authoritative. Otherwise both clients
  /// bootstrap the same Markdown using Nextcloud Text's deterministic seed.
  static Future<CollabDocument> open({
    required String markdown,
    Uint8List? state,
  }) async {
    final runtime = await JsRuntime.spawn();
    final document = CollabDocument._(runtime);
    try {
      await runtime.setGlobal('entropy', document._entropy());
      await runtime.evaluate(_environment);
      await runtime.evaluate(collabBundle);
      await runtime.evaluate(
        'globalThis.docCall = OwnNotesCollab.call; void 0',
      );
      document._markdown = await document._call('open', {
        'markdown': markdown,
        'state': state,
      }) as String;
      return document;
    } catch (_) {
      await runtime.dispose();
      rethrow;
    }
  }

  final JsIsolateRuntime _runtime;
  final _random = Random.secure();
  late String _markdown;
  bool _closed = false;

  String get markdown => _markdown;
  Future<Uint8List> get state async => await _call('state') as Uint8List;

  /// Returns a raw Yjs V1 update, or empty bytes for a source-only change.
  Future<Uint8List> edit(String markdown) async {
    final change = await _call('edit', markdown) as Uint8List;
    _markdown = markdown;
    return change;
  }

  Future<void> apply(Uint8List update) async {
    _markdown = await _call('apply', update) as String;
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await _runtime.dispose();
  }

  Future<Object?> _call(String operation, [Object? value]) async {
    if (_closed) throw StateError('Document is closed');
    try {
      return await _runtime.call('docCall', [operation, value, _entropy()]);
    } on JsException {
      throw const UnsupportedCollabMarkdown();
    }
  }

  // lib0 asks for entropy only when it creates a Yjs client or document ID.
  Uint8List _entropy() =>
      Uint8List.fromList(List.generate(512, (_) => _random.nextInt(256)));

  static const _environment = r'''
var cursor = 0;
var crypto = { getRandomValues(target) {
  const bytes = new Uint8Array(target.buffer, target.byteOffset, target.byteLength);
  if (cursor + bytes.length > entropy.length) throw Error('Random buffer exhausted');
  bytes.set(entropy.subarray(cursor, cursor + bytes.length));
  cursor += bytes.length;
  return target;
} };
var console = { log(){}, warn(){}, error(){}, info(){}, debug(){}, trace(){} };
''';
}
