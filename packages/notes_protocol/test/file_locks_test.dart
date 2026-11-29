import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:test/test.dart';

const path = '/Notes/A.md';
const href = '/sub/remote.php/dav/files/user/Notes/A.md';
const own =
    '<n:lock>1</n:lock><n:lock-owner-type>0</n:lock-owner-type><n:lock-owner>user</n:lock-owner>';
const foreign =
    '<n:lock>1</n:lock><n:lock-owner-type>0</n:lock-owner-type><n:lock-owner>other</n:lock-owner><n:lock-owner-displayname>A &amp; B</n:lock-owner-displayname>';
const app =
    '<n:lock>1</n:lock><n:lock-owner-type>1</n:lock-owner-type><n:lock-owner-editor>Text</n:lock-owner-editor>';
const token =
    '<n:lock>1</n:lock><n:lock-owner-type>2</n:lock-owner-type><n:lock-owner>user</n:lock-owner>';
const free = '<n:lock/>';

http.Response props(
  String locks, {
  int id = 7,
  String etag = '"dav1"',
  String permissions = 'RGW',
  String url = href,
  String failed = '',
}) => http.Response(
  '<d:multistatus xmlns:d="DAV:" xmlns:o="http://owncloud.org/ns" xmlns:n="http://nextcloud.org/ns">'
  '<d:response><d:href>$url</d:href><d:propstat><d:prop><o:fileid>$id</o:fileid><o:permissions>$permissions</o:permissions>'
  '<d:getetag>$etag</d:getetag>$locks</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
  '<d:propstat><d:prop>$failed</d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response></d:multistatus>',
  207,
);

SharingClient dav(Future<http.Response> Function(http.Request) send) =>
    SharingClient(
      base: ServerBase.parse('https://example.test/sub'),
      transport: MockClient(send),
      loginName: 'user',
      appPassword: 'test',
    );

void main() {
  test(
    'only a verified user lock of this exact account can be unlocked',
    () async {
      for (final c in [
        (foreign, NoteLockKind.otherUser, 'A & B'),
        (app, NoteLockKind.app, 'Text'),
        (token, NoteLockKind.client, null),
        (
          '<n:lock>1</n:lock><n:lock-owner>user</n:lock-owner>',
          NoteLockKind.unknown,
          null,
        ),
        (
          '<n:lock/><n:lock-owner-type>2</n:lock-owner-type>',
          NoteLockKind.unknown,
          null,
        ),
        ('', NoteLockKind.unsupported, null),
      ]) {
        final client = dav((r) async {
          expect(r.method, 'PROPFIND');
          expect(r.url.path, href);
          expect(r.headers['Depth'], '0');
          return props(c.$1, failed: own);
        });
        final shown = await client.fileLock(path, 7);
        expect(shown.kind, c.$2);
        expect(shown.holder, c.$3);
        expect(shown.canLock || shown.canUnlock, isFalse);
        await expectLater(
          client.changeFileLock(shown, lock: false),
          throwsA(isA<FileLockChanged>()),
        );
      }
    },
  );

  test('read-only file, missing or weak ETag cannot be locked', () async {
    for (final response in [
      props(free, permissions: 'RG'),
      props(free, etag: 'W/"dav1"'),
      props(free, etag: ''),
    ]) {
      final client = dav((_) async => response);
      expect((await client.fileLock(path, 7)).canLock, isFalse);
    }
  });

  test(
    'a stale path, file ID, ETag or different lock cannot trigger UNLOCK',
    () async {
      for (final replacement in [
        props(own, id: 8),
        props(own, url: '/unexpected'),
        props(own, etag: '"replacement"'),
        props(app),
        props(token),
        props(foreign),
      ]) {
        var requests = 0;
        final client = dav((r) async {
          expect(r.method, 'PROPFIND');
          return requests++ == 0 ? props(own) : replacement;
        });
        final shown = await client.fileLock(path, 7);
        await expectLater(
          client.changeFileLock(shown, lock: false),
          throwsA(anyOf(isA<FileLockChanged>(), isA<NotesProtocolException>())),
        );
        expect(requests, 2);
      }
    },
  );

  test('a user mutation is ETag-bound, never retried, and read back', () async {
    for (final lock in [true, false]) {
      for (final status in [200, 412, 423, 503]) {
        var writes = 0, reads = 0;
        final client = dav((r) async {
          if (r.method == 'PROPFIND') {
            reads++;
            return props((writes == 0) == lock ? free : own);
          }
          expect(r.method, lock ? 'LOCK' : 'UNLOCK');
          expect(r.headers['If-Match'], '"dav1"');
          expect(r.headers['X-User-Lock'], '1');
          expect(r.headers.containsKey('Lock-Token'), isFalse);
          writes++;
          return http.Response('', status);
        });
        final shown = await client.fileLock(path, 7);
        final result = client.changeFileLock(shown, lock: lock);
        if (status == 200) {
          expect(
            (await result).kind,
            lock ? NoteLockKind.ownUser : NoteLockKind.unlocked,
          );
        } else {
          await expectLater(
            result,
            throwsA(
              status == 503
                  ? isA<NotesHttpException>()
                  : isA<FileLockChanged>(),
            ),
          );
        }
        expect(writes, 1);
        expect(reads, status == 200 ? 3 : 2);
      }
    }
  });
}
