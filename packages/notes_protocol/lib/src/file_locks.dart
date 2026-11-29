part of 'sharing.dart';

enum NoteLockKind {
  unsupported,
  unlocked,
  ownUser,
  otherUser,
  app,
  client,
  unknown,
}

final class NoteFileLock {
  const NoteFileLock._(
    this.fileId,
    this.path,
    this.kind,
    this.holder,
    this._etag,
    this._writable,
  );

  final int fileId;
  final String path;
  final NoteLockKind kind;
  final String? holder;
  final String? _etag;
  final bool _writable;

  bool get canLock =>
      kind == NoteLockKind.unlocked && _writable && _etag != null;
  bool get canUnlock => kind == NoteLockKind.ownUser && _etag != null;
}

/// The displayed state no longer authorizes the requested change.
final class FileLockChanged implements Exception {
  const FileLockChanged();
}

final _lockProperties = utf8.encode(
  '<d:propfind xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns" '
  'xmlns:nc="http://nextcloud.org/ns"><d:prop><d:getetag/><oc:fileid/>'
  '<oc:permissions/><nc:lock/><nc:lock-owner-type/><nc:lock-owner/>'
  '<nc:lock-owner-displayname/><nc:lock-owner-editor/></d:prop></d:propfind>',
);

extension NoteFileLocking on SharingClient {
  Future<NoteFileLock> fileLock(String path, int fileId) async {
    noteId(fileId);
    final uri = _dav(_sharePath(path));
    final response = await _send(
      'PROPFIND',
      uri,
      headers: {'Depth': '0', 'Content-Type': 'application/xml'},
      body: _lockProperties,
    );
    if (response.statusCode != 207) {
      throw NotesHttpException(response.statusCode, mayHaveApplied: false);
    }
    final XmlDocument document;
    try {
      final xml = utf8.decode(response.bodyBytes);
      if (RegExp(r'<!DOCTYPE\b', caseSensitive: false).hasMatch(xml)) {
        throw const NotesProtocolException('invalid_lock_properties');
      }
      document = XmlDocument.parse(xml);
    } on FormatException {
      throw const NotesProtocolException('invalid_lock_properties');
    } on XmlException {
      throw const NotesProtocolException('invalid_lock_properties');
    }
    final root = document.rootElement;
    final node = root
        .findElements('response', namespaceUri: 'DAV:')
        .singleOrNull;
    final href = node?.findElements('href', namespaceUri: 'DAV:').singleOrNull;
    if (root.localName != 'multistatus' ||
        root.namespaceUri != 'DAV:' ||
        node == null ||
        href == null ||
        _listedPath(href.innerText.trim(), uri, path) != path) {
      throw const NotesProtocolException('invalid_lock_response');
    }
    final nodeStatus = node.getElement('status', namespaceUri: 'DAV:');
    if (nodeStatus != null && !_successfulDavStatus(nodeStatus.innerText)) {
      throw const FileLockChanged();
    }
    final props = <(String?, String), String>{};
    for (final stat in node.findElements('propstat', namespaceUri: 'DAV:')) {
      final status = stat
          .getElement('status', namespaceUri: 'DAV:')
          ?.innerText
          .trim();
      if (status != null &&
          RegExp(r'^HTTP/\d+(?:\.\d+)? 404(?: |$)').hasMatch(status)) {
        continue;
      }
      final prop = stat.getElement('prop', namespaceUri: 'DAV:');
      if (prop == null || status == null || !_successfulDavStatus(status)) {
        throw const NotesProtocolException('invalid_lock_properties');
      }
      for (final item in prop.childElements) {
        final key = (item.namespaceUri, item.localName);
        if (props.containsKey(key) || item.childElements.isNotEmpty) {
          throw const NotesProtocolException('invalid_lock_properties');
        }
        props[key] = item.innerText;
      }
    }
    const oc = 'http://owncloud.org/ns', nc = 'http://nextcloud.org/ns';
    if (int.tryParse(props[(oc, 'fileid')] ?? '') != fileId) {
      throw const FileLockChanged();
    }
    final tag = props[('DAV:', 'getetag')];
    final etag = tag != null && tag.startsWith('"') && isListEtag(tag)
        ? tag
        : null;
    final owner = props[(nc, 'lock-owner')];
    final ownerType = props[(nc, 'lock-owner-type')];
    final kind = switch (props[(nc, 'lock')]) {
      null => NoteLockKind.unsupported,
      '' ||
      '0' ||
      'false' when ownerType == null && owner == null => NoteLockKind.unlocked,
      '1' || 'true' => switch (ownerType) {
        '0' when owner == loginName => NoteLockKind.ownUser,
        '0' => NoteLockKind.otherUser,
        '1' => NoteLockKind.app,
        '2' => NoteLockKind.client,
        _ => NoteLockKind.unknown,
      },
      _ => NoteLockKind.unknown,
    };
    final holder = [
      props[(nc, 'lock-owner-displayname')],
      props[(nc, 'lock-owner-editor')],
      if (kind == NoteLockKind.ownUser || kind == NoteLockKind.otherUser) owner,
    ].whereType<String>().where((s) => s.trim().isNotEmpty).firstOrNull;
    return NoteFileLock._(
      fileId,
      path,
      kind,
      holder,
      etag,
      props[(oc, 'permissions')]?.contains('W') == true,
    );
  }

  /// A single interactive operation. Lock changes propagate the DAV ETag.
  /// Re-read first, then bind the request to that exact version of the file.
  Future<NoteFileLock> changeFileLock(
    NoteFileLock shown, {
    required bool lock,
  }) async {
    if (!(lock ? shown.canLock : shown.canUnlock)) {
      throw const FileLockChanged();
    }
    final fresh = await fileLock(shown.path, shown.fileId);
    if (fresh._etag != shown._etag ||
        !(lock ? fresh.canLock : fresh.canUnlock)) {
      throw const FileLockChanged();
    }
    final response = await _send(
      lock ? 'LOCK' : 'UNLOCK',
      _dav(fresh.path),
      headers: {'X-User-Lock': '1', 'If-Match': fresh._etag!},
    );
    if (response.statusCode == 412 || response.statusCode == 423) {
      throw const FileLockChanged();
    }
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw NotesHttpException(response.statusCode, mayHaveApplied: true);
    }
    final after = await fileLock(shown.path, shown.fileId);
    if (after.kind != (lock ? NoteLockKind.ownUser : NoteLockKind.unlocked)) {
      throw const FileLockChanged();
    }
    return after;
  }
}
