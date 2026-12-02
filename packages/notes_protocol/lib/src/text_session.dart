part of 'client.dart';

/// Updates returned by the Text server, including echoes of local changes.
/// Advance to [version] only after applying every update to the Yjs document.
final class TextChanges {
  const TextChanges._(this.version, this.updates, this.readOnly, this.hasMore);

  final int version;
  final List<Uint8List> updates;
  final bool? readOnly;
  final bool hasMore;
}

extension TextCollaboration on NotesClient {
  Future<TextSession> openTextSession(int fileId) async {
    noteId(fileId);
    final data = await _textCall(fileId, 'create', {'fileId': fileId});
    if (data
        case {
          'document': {
            'id': final int documentId,
            'baseVersionEtag': final String tag,
          },
          'session': {
            'documentId': final int sessionDocument,
            'id': final int id,
            'token': final String token,
          },
        }
        when documentId == fileId &&
            sessionDocument == fileId &&
            id > 0 &&
            token.isNotEmpty &&
            tag.isNotEmpty) {
      final session = TextSession._(this, fileId, id, token, tag);
      try {
        session._initialize(data);
        return session;
      } catch (_) {
        // The server already opened the session and may have taken its app lock.
        await session.close();
        rethrow;
      }
    }
    throw const NotesProtocolException('invalid_text_session');
  }

  Future<Object?> _textCall(
    int fileId,
    String operation,
    Map<String, Object> body,
  ) async {
    final response = await _send(
      operation == 'create' ? 'PUT' : 'POST',
      base.textSession(fileId, operation),
      headers: const {'OCS-APIRequest': 'true'},
      body: body,
      changesServer: operation != 'sync',
    );
    _expectOk(response, mutation: operation != 'sync');
    return _json(response);
  }
}

/// One account's authenticated Nextcloud Text session for one file.
final class TextSession {
  TextSession._(this._client, this.fileId, this._id, this._token, this._tag);

  final NotesClient _client;
  final int fileId;
  final int _id;
  final String _token;
  final String _tag;
  bool _closed = false;
  late bool _readOnly;
  bool get readOnly => _readOnly;

  /// Exactly one of these is present. State and updates use Yjs V1 encoding.
  late final String? initialContent;
  late final Uint8List? initialState;
  late final int initialVersion;

  void _initialize(Map<Object?, Object?> data) {
    if (data case {
      'document': {'lastSavedVersion': final int saved},
      'readOnly': final bool readonly,
      'content': final content,
      'documentState': final state,
    } when saved >= 0) {
      _readOnly = readonly;
      if (state is String && state.isNotEmpty) {
        initialState = _bytes(state);
        initialContent = null;
        initialVersion = saved;
        return;
      }
      if (state == null && content is String) {
        initialState = null;
        initialContent = content;
        initialVersion = 0;
        return;
      }
    }
    throw const NotesProtocolException('invalid_text_initial_state');
  }

  Future<Object?> _call(
    String operation, [
    Map<String, Object> extra = const {},
  ]) {
    if (_closed) throw StateError('Text session is closed');
    return _client._textCall(fileId, operation, {
      'documentId': fileId,
      'sessionId': _id,
      'sessionToken': _token,
      'baseVersionEtag': _tag,
      ...extra,
    });
  }

  /// Read one server page. Repeating a cursor replays the same Yjs updates.
  Future<TextChanges> sync(int version) async {
    RangeError.checkNotNegative(version, 'version');
    final steps = await _syncPage(version);
    return _readSteps(version, steps, readonly: _readOnly);
  }

  Future<List<Object?>> _syncPage(int version) async {
    final data = await _call('sync', {'version': version});
    if (data case {
      'document': {'id': final id, 'baseVersionEtag': final tag},
      'readOnly': final bool readonly,
      'steps': final List<Object?> steps,
    } when id == fileId && tag == _tag) {
      _readOnly = readonly;
      return steps;
    }
    throw const NotesProtocolException('invalid_text_sync');
  }

  /// Send raw Yjs V1 updates and wait for their own session's server echo.
  Future<TextChanges> push(int version, List<Uint8List> updates) async {
    RangeError.checkNotNegative(version, 'version');
    if (_readOnly) throw StateError('Text session is read only');
    if (updates.isEmpty || updates.any((u) => u.isEmpty)) {
      throw ArgumentError('Empty Text update');
    }
    final frames = updates.map(_updateFrame).toList();
    final data = await _call('push', {
      'version': version,
      'steps': frames,
      'awareness': '',
    });
    if (data is! Map<String, Object?> || data['steps'] is! List<Object?>) {
      throw const MutationUncertain();
    }
    var steps = data['steps'] as List<Object?>;
    final received = <Uint8List>[];
    var cursor = version;
    while (true) {
      final changes = _readSteps(cursor, steps);
      received.addAll(changes.updates);
      if (steps.any((s) => _matchesEcho(s, frames))) {
        return TextChanges._(
          changes.version,
          received,
          _readOnly,
          changes.hasMore,
        );
      }
      // Text limits a response to 1000 rows. A local echo can be on the next page.
      if (!changes.hasMore) throw const MutationUncertain();
      cursor = changes.version;
      steps = await _syncPage(cursor);
    }
  }

  bool _matchesEcho(Object? step, List<String> frames) {
    if (step case {
      'sessionId': final id,
      'data': final List<Object?> data,
    } when id == _id && data.length == frames.length) {
      for (var i = 0; i < frames.length; ++i) {
        if (data[i] != frames[i]) return false;
      }
      return true;
    }
    return false;
  }

  TextChanges _readSteps(int version, List<Object?> steps, {bool? readonly}) {
    final updates = <Uint8List>[];
    var latest = version;
    for (final step in steps) {
      if (step case {
        'version': final int next,
        'data': final List<Object?> frames,
      } when next > latest && frames.isNotEmpty) {
        for (final frame in frames) {
          if (frame is! String) {
            throw const NotesProtocolException('invalid_text_step');
          }
          updates.add(_updatePayload(frame));
        }
        latest = next;
      } else {
        throw const NotesProtocolException('invalid_text_step');
      }
    }
    return TextChanges._(latest, updates, readonly, steps.length >= 1000);
  }

  /// Returns false if the server still has an older saved version. An outside
  /// change is reported as HTTP 409 and is never force-overwritten.
  Future<bool> save(
    int version, {
    required String markdown,
    required Uint8List documentState,
    bool manualSave = true,
  }) async {
    RangeError.checkNotNegative(version, 'version');
    if (_readOnly) throw StateError('Text session is read only');
    if (documentState.isEmpty) throw ArgumentError('Empty Text document state');
    final data = await _call('save', {
      'version': version,
      'autosaveContent': markdown,
      'documentState': base64Encode(documentState),
      'manualSave': manualSave,
      'force': false,
    });
    if (data case {
      'document': {
        'id': final id,
        'baseVersionEtag': final tag,
        'lastSavedVersion': final int saved,
      },
    } when id == fileId && tag == _tag && saved >= 0) {
      return saved >= version;
    }
    throw const MutationUncertain();
  }

  Future<void> close() async {
    if (_closed) return;
    final result = await _call('close');
    if (result is! List<Object?> || result.isNotEmpty) {
      throw const NotesProtocolException('invalid_text_close');
    }
    _closed = true;
  }
}

Uint8List _bytes(String encoded) {
  try {
    return base64Decode(encoded);
  } on FormatException {
    throw const NotesProtocolException('invalid_text_encoding');
  }
}

String _updateFrame(Uint8List update) {
  final message = BytesBuilder(copy: false)..add([0, 2]);
  var length = update.length;
  while (length >= 128) {
    message.addByte(128 + length % 128);
    length ~/= 128;
  }
  message.addByte(length);
  message.add(update);
  return base64Encode(message.takeBytes());
}

Uint8List _updatePayload(String encoded) {
  final frame = _bytes(encoded);
  // The Text server stores sync step 2 and sync update frames.
  if (frame.length >= 3 && frame[0] == 0 && (frame[1] == 1 || frame[1] == 2)) {
    var length = 0;
    for (var i = 2; i < frame.length && i < 7; ++i) {
      final byte = frame[i];
      length += (byte & 127) << ((i - 2) * 7);
      if (byte < 128) {
        if (length > 0 && length == frame.length - i - 1) {
          return Uint8List.sublistView(frame, i + 1);
        }
        break;
      }
    }
  }
  throw const NotesProtocolException('invalid_text_update_frame');
}
