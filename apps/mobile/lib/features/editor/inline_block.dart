import 'package:flutter/widgets.dart';
import '../../core/markdown/live_controller.dart';
import '../../core/markdown/markdown_document.dart';

/// Projects one source range into an editable field. The full controller is
/// still the document used by undo, typing commands, saving and sync.
class InlineBlock {
  InlineBlock(this.document) : _previous = document.text {
    document.addListener(_fromDocument);
    field.addListener(_fromField);
  }

  final MarkdownTextController document;
  final field = MarkdownTextController();
  SourceRange? range;
  String _previous;
  bool _updating = false;

  void open(SourceRange block, int caret) {
    _updating = true;
    range = block;
    document.selection = TextSelection.collapsed(
      offset: caret.clamp(block.start, block.end),
    );
    field.value = _slice(document.value, block);
    _previous = document.text;
    _updating = false;
  }

  void close() {
    if (range == null) return;
    range = null;
    document.clearComposing();
  }

  void _fromField() {
    final active = range;
    if (_updating || active == null) return;
    final local = field.value;
    final source = document.text;
    final text = local.text == active.of(source)
        ? source
        : source.replaceRange(active.start, active.end, local.text);
    _updating = true;
    range = SourceRange(active.start, active.start + local.text.length);
    _previous = text;
    document.value = TextEditingValue(
      text: text,
      selection: _shift(local.selection, active.start, text.length),
      composing: _composition(local.composing, active.start, text.length),
    );
    _updating = false;
  }

  void _fromDocument() {
    if (_updating) return;
    final value = document.value;
    final before = _previous;
    _previous = value.text;
    var active = range;
    if (active == null) return;
    if (before != value.text) {
      active = _changedRange(before, value.text, active);
      range = active;
      if (active == null) return;
    }
    _updating = true;
    field.value = _slice(value, active);
    _updating = false;
  }

  /// Keep typing in the same block for edits before, inside or after it.
  /// A replacement crossing its boundary returns to the rendered document.
  static SourceRange? _changedRange(
    String old,
    String text,
    SourceRange block,
  ) {
    final delta = text.length - old.length;
    if (block.end + delta >= block.start &&
        text.startsWith(old.substring(0, block.start)) &&
        text.endsWith(old.substring(block.end))) {
      return SourceRange(block.start, block.end + delta);
    }
    var prefix = 0;
    while (prefix < old.length &&
        prefix < text.length &&
        old.codeUnitAt(prefix) == text.codeUnitAt(prefix)) {
      prefix++;
    }
    if (prefix >= block.end) return block;
    var end = old.length;
    var newEnd = text.length;
    while (end > prefix &&
        newEnd > prefix &&
        old.codeUnitAt(end - 1) == text.codeUnitAt(newEnd - 1)) {
      end--;
      newEnd--;
    }
    if (end <= block.start) {
      return SourceRange(block.start + delta, block.end + delta);
    }
    return null;
  }

  static TextEditingValue _slice(TextEditingValue full, SourceRange block) =>
      TextEditingValue(
        text: block.of(full.text),
        selection: _shift(full.selection, -block.start, block.length),
        composing: _composition(full.composing, -block.start, block.length),
      );

  static TextSelection _shift(TextSelection selection, int delta, int length) =>
      selection.isValid
      ? selection.copyWith(
          baseOffset: (selection.baseOffset + delta).clamp(0, length),
          extentOffset: (selection.extentOffset + delta).clamp(0, length),
        )
      : selection;

  static TextRange _composition(TextRange range, int delta, int length) {
    if (!range.isValid ||
        range.start + delta < 0 ||
        range.end + delta > length) {
      return TextRange.empty;
    }
    return TextRange(start: range.start + delta, end: range.end + delta);
  }

  void dispose() {
    document.removeListener(_fromDocument);
    field.dispose();
  }
}
