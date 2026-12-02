import 'dart:math';

import 'recovery.dart' show mergeThreeWay;

/// A saved snapshot can already include another person's edit on the same
/// line. Preserve independent edits, including edits on both sides of
/// an unchanged word within one line.
String? mergeCollaborativeText(String base, String local, String remote) {
  if (local == remote || remote == base) return local;
  if (local == base) return remote;
  final a = _replacement(base, local);
  final b = _replacement(base, remote);
  if (a.end <= b.start) {
    return base
        .replaceRange(b.start, b.end, b.text)
        .replaceRange(a.start, a.end, a.text);
  }
  if (b.end <= a.start) {
    return base
        .replaceRange(a.start, a.end, a.text)
        .replaceRange(b.start, b.end, b.text);
  }
  final byLine = mergeThreeWay(base, local, remote);
  if (byLine != null) return byLine;
  // Trim the shared prefix and suffix before comparing individual characters.
  final start = min(a.start, b.start), end = max(a.end, b.end);
  final merged = mergeThreeWay(
    base.substring(start, end),
    local.substring(start, end + local.length - base.length),
    remote.substring(start, end + remote.length - base.length),
    byCharacter: true,
  );
  return merged == null ? null : base.replaceRange(start, end, merged);
}

({int start, int end, String text}) _replacement(String old, String next) {
  var start = 0, end = old.length, nextEnd = next.length;
  while (start < end &&
      start < nextEnd &&
      old.codeUnitAt(start) == next.codeUnitAt(start)) {
    start++;
  }
  if (_splitsPair(old, start) || _splitsPair(next, start)) start--;
  while (end > start &&
      nextEnd > start &&
      old.codeUnitAt(end - 1) == next.codeUnitAt(nextEnd - 1)) {
    end--;
    nextEnd--;
  }
  if (_splitsPair(old, end) || _splitsPair(next, nextEnd)) {
    end++;
    nextEnd++;
  }
  return (start: start, end: end, text: next.substring(start, nextEnd));
}

bool _splitsPair(String text, int offset) =>
    offset > 0 &&
    offset < text.length &&
    (text.codeUnitAt(offset - 1) & 0xfc00) == 0xd800 &&
    (text.codeUnitAt(offset) & 0xfc00) == 0xdc00;
