import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notes_protocol/notes_protocol.dart';
import 'package:test/test.dart';

const doc = {'id': 42, 'baseVersionEtag': 'text-base', 'lastSavedVersion': 0};
const open = {
  'session': {'id': 17, 'token': 'session-token', 'documentId': 42},
  'document': doc,
  'content': 'Sample',
  'documentState': null,
  'readOnly': false,
};

NotesClient client(
  http.Response Function(String, Map<String, Object?>) operation,
) => NotesClient(
  base: ServerBase.parse('https://cloud.example/nc'),
  loginName: 'user',
  appPassword: 'test-password',
  transport: MockClient((r) async {
    expect(r.url.path, startsWith('/nc/index.php/apps/text/session/42/'));
    expect(r.followRedirects, isFalse);
    expect(r.headers['ocs-apirequest'], 'true');
    expect(
      r.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('user:test-password'))}',
    );
    final name = r.url.pathSegments.last;
    final body = jsonDecode(r.body) as Map<String, Object?>;
    expect(r.method, name == 'create' ? 'PUT' : 'POST');
    if (name == 'create') {
      expect(body, {'fileId': 42});
    } else {
      expect(body['sessionToken'], 'session-token');
      expect(body['sessionId'], 17);
      expect(body['documentId'], 42);
      expect(body['baseVersionEtag'], 'text-base');
    }
    return operation(name, body);
  }),
);

http.Response json(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json'},
);

void main() {
  test(
    'push consumes earlier remote steps and confirms the local batch on a later page',
    () async {
      final update = Uint8List.fromList(List.generate(135, (i) => i));
      final encoded = base64Encode([0, 2, 135, 1, ...update]);
      var pulls = 0;
      final session = await client((name, body) {
        if (name == 'create') return json(open);
        if (name == 'push') {
          expect(body['steps'], [encoded]);
          expect(body['awareness'], '');
          expect(body['version'], 10);
          return json({
            'version': 0,
            'steps': List.generate(
              1000,
              (i) => {
                'sessionId': 2,
                'version': 12 + i,
                'data': ['AAECAAA='],
              },
            ),
          });
        }
        if (name == 'sync') {
          ++pulls;
          expect(body['version'], 1011);
          return json({
            'document': doc,
            'readOnly': false,
            'steps': [
              {
                'version': 1015,
                'sessionId': 17,
                'data': [encoded],
              },
            ],
          });
        }
        return json([]);
      }).openTextSession(42);
      final result = await session.push(10, [update]);
      expect(result.version, 1015);
      expect(result.updates.length, 1001);
      expect(result.updates.first, [0, 0]);
      expect(result.updates.last, update);
      expect(pulls, 1);
      await session.close();
      await session.close();
      await expectLater(session.sync(0), throwsStateError);
    },
  );

  test('a successful HTTP push without our own echo is unconfirmed', () async {
    final session = await client(
      (name, body) => name == 'create'
          ? json(open)
          : json({
              'version': 0,
              'steps': [
                {'sessionId': 19, 'version': 9, 'data': body['steps']},
              ],
            }),
    ).openTextSession(42);
    await expectLater(
      session.push(0, [
        Uint8List.fromList([0, 0]),
      ]),
      throwsA(isA<MutationUncertain>()),
    );
  });

  test('poll rejects damaged frames and will replay the same cursor', () async {
    var damaged = true;
    final session = await client((name, body) {
      if (name == 'create') return json(open);
      expect(body['version'], 0);
      return json({
        'document': doc,
        'readOnly': true,
        'steps': [
          {
            'version': 27,
            'data': [damaged ? 'AAIDAAA=' : 'AAICAAA='],
          },
        ],
      });
    }).openTextSession(42);
    await expectLater(session.sync(0), throwsA(isA<NotesProtocolException>()));
    damaged = false;
    final seen = await session.sync(0);
    expect(seen.updates.single, [0, 0]);
    expect(seen.version, 27);
    expect(session.readOnly, isTrue);
    await expectLater(session.push(27, [Uint8List(2)]), throwsStateError);
    await expectLater(
      session.save(27, markdown: 'x', documentState: Uint8List(2)),
      throwsStateError,
    );
  });

  test('save handles throttling, confirmation and outside changes', () async {
    var saved = 20;
    final session = await client((name, body) {
      if (name == 'create') return json(open);
      expect(body['force'], isFalse);
      expect(body['manualSave'], isFalse);
      expect(body['documentState'], 'AAA=');
      expect(body['autosaveContent'], 'x');
      return saved == -1
          ? json({'outsideChange': 'changed'}, 409)
          : json({
              'document': {...doc, 'lastSavedVersion': saved},
            });
    }).openTextSession(42);
    Future<bool> save() => session.save(
      22,
      markdown: 'x',
      documentState: Uint8List(2),
      manualSave: false,
    );
    expect(await save(), isFalse);
    saved = 22;
    expect(await save(), isTrue);
    saved = -1;
    await expectLater(
      save(),
      throwsA(
        isA<NotesHttpException>().having((e) => e.statusCode, 'status', 409),
      ),
    );
  });

  test(
    'an unreadable initial snapshot releases its already-open session',
    () async {
      final operations = <String>[];
      final notes = client((name, _) {
        operations.add(name);
        return name == 'create'
            ? json({...open, 'documentState': 'invalid!'})
            : json([]);
      });
      await expectLater(
        notes.openTextSession(42),
        throwsA(isA<NotesProtocolException>()),
      );
      expect(operations, ['create', 'close']);
    },
  );
}
