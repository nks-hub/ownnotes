import 'package:notes_store/notes_store.dart';
import 'package:test/test.dart';

void main() {
  test('two people can edit separate words of the same line', () {
    expect(
      mergeCollaborativeText('one two three', 'One two three', 'one two Three'),
      'One two Three',
    );
    expect(mergeCollaborativeText('AB', 'AxxB', 'AyyB'), 'AxxyyB');
    expect(mergeCollaborativeText('word', 'mine', 'theirs'), isNull);
  });

  test('simultaneous replacements cannot splice halves of two emoji', () {
    expect(
      mergeCollaborativeText(
        String.fromCharCode(0x1f600),
        String.fromCharCode(0x1fa00),
        String.fromCharCode(0x1f603),
      ),
      isNull,
    );
  });
}
