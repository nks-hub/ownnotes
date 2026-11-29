import 'dart:math' as math;
import 'dart:ui' show DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/design.dart';
import 'editor_pane.dart';

class NotebookPanePreferences extends ChangeNotifier {
  static const _navigationKey = 'notebook.navigationWidth';
  static const _listKey = 'notebook.listWidth';
  static const _visibilityKey = 'notebook.showCategories';
  double? navigation;
  double? list;
  bool? _showCategories;
  bool get showCategories => _showCategories ?? true;
  bool _disposed = false;
  Future<void> _pending = Future.value();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    try {
      final prefs = SharedPreferencesAsync();
      final savedNavigation = await prefs.getDouble(_navigationKey);
      final savedList = await prefs.getDouble(_listKey);
      final savedVisibility = await prefs.getBool(_visibilityKey);
      if (_disposed) return;
      if (savedNavigation != null && savedNavigation.isFinite) {
        navigation ??= savedNavigation;
      }
      if (savedList != null && savedList.isFinite) list ??= savedList;
      _showCategories ??= savedVisibility;
      if (navigation != null || list != null || savedVisibility != null) {
        notifyListeners();
      }
    } catch (_) {
      // Native preferences may be unavailable. Keep the window defaults.
    }
  }

  void resize(bool categories, double width) {
    if (categories) {
      navigation = width;
    } else {
      list = width;
    }
    notifyListeners();
  }

  void save(bool categories) {
    final width = categories ? navigation : list;
    if (width == null) return;
    final key = categories ? _navigationKey : _listKey;
    _write((prefs) => prefs.setDouble(key, width));
  }

  void toggleCategories() {
    final visible = !showCategories;
    _showCategories = visible;
    notifyListeners();
    _write((prefs) => prefs.setBool(_visibilityKey, visible));
  }

  void _write(Future<void> Function(SharedPreferencesAsync) persist) {
    _pending = _pending.then((_) async {
      try {
        await persist(SharedPreferencesAsync());
      } catch (_) {
        // The current window keeps its layout if preferences cannot be saved.
      }
    });
  }
}

bool hasFixedBookHinge(MediaQueryData media, Rect fold) =>
    fold.width > 0 ||
    media.displayFeatures.any(
      (feature) =>
          feature.bounds == fold &&
          (feature.type == DisplayFeatureType.hinge ||
              feature.state != DisplayFeatureState.postureFlat),
    );

class PanelWidth {
  const PanelWidth(this.min, this.max, this.value);
  factory PanelWidth.fit(double min, double max, double requested) {
    final upper = math.max(0.0, max);
    final lower = math.min(min, upper);
    return PanelWidth(lower, upper, requested.clamp(lower, upper));
  }
  final double min;
  final double max;
  final double value;
}

/// A flat crease suggests a starting position. A hinge is a fixed boundary.
class NotebookWidths {
  NotebookWidths({
    required double width,
    required bool desktop,
    required bool navigation,
    required double textScale,
    required double? savedNavigation,
    required double? savedList,
    Rect? fold,
    bool fixedHinge = false,
  }) : divider = dividerWidth(desktop) {
    final scale = textScale.clamp(1.0, 1.5);
    final half = (width - divider) / 2;
    final minList = math.min(214 * scale, half);
    final minEditor = math.min(256 * scale, half);
    final split = fold != null && fixedHinge;
    final leftAvailable = split ? fold.left : width - minEditor - divider;
    categories = navigation
        ? PanelWidth.fit(
            176 * scale,
            math.min(440, leftAvailable - minList - divider),
            savedNavigation ?? navigationWidthFor(width, desktop: desktop),
          )
        : const PanelWidth(0, 0, 0);
    final start = navigation ? categories.value + divider : 0.0;
    final available = leftAvailable - start;
    if (split) {
      list = PanelWidth(available, available, available);
      editorStart = fold.right + (fold.width == 0 ? 1 : 0);
    } else {
      final defaultWidth = fold == null
          ? listWidthFor(
              width,
              desktop: desktop,
              withNavigation: navigation,
              textScale: textScale,
            )
          : fold.center.dx - start - divider / 2;
      list = PanelWidth.fit(
        minList,
        math.min(640, available),
        savedList ?? defaultWidth,
      );
      editorStart = start + list.value + divider;
    }
    listEnd = start + list.value;
  }

  final double divider;
  late final PanelWidth categories;
  late final PanelWidth list;
  late final double listEnd;
  late final double editorStart;

  static double dividerWidth(bool desktop) => desktop ? 12 : 24;

  static PanelWidth drawer(double available, double textScale, double? saved) {
    return PanelWidth.fit(
      176 * textScale.clamp(1.0, 1.5),
      math.min(440, available),
      saved ?? 304,
    );
  }
}

/// A splitter with drag, keyboard and platform accessibility actions.
class NotebookDivider extends StatefulWidget {
  const NotebookDivider({
    super.key,
    required this.label,
    required this.range,
    required this.width,
    required this.onChanged,
    required this.onFinished,
  });

  final String label;
  final PanelWidth range;
  final double width;
  final ValueChanged<double> onChanged;
  final VoidCallback onFinished;

  @override
  State<NotebookDivider> createState() => _NotebookDividerState();
}

class _NotebookDividerState extends State<NotebookDivider> {
  final _focus = FocusNode();
  bool _hover = false;
  bool _focused = false;
  bool _dragging = false;
  double _startX = 0;
  double _startWidth = 0;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _adjust(double value) {
    final range = widget.range;
    final next = value.clamp(range.min, range.max);
    if (next == range.value) return;
    widget.onChanged(next);
    widget.onFinished();
  }

  void _finishDrag() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final range = widget.range;
    final forward = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final previous = (range.value - 24).clamp(range.min, range.max);
    final next = (range.value + 24).clamp(range.min, range.max);
    final active = _hover || _focused || _dragging;
    final colors = context.own;
    return Semantics(
      container: true,
      slider: true,
      focusable: true,
      focused: _focused,
      label: widget.label,
      value: '${range.value.round()}',
      decreasedValue: previous < range.value ? '${previous.round()}' : null,
      increasedValue: next > range.value ? '${next.round()}' : null,
      onDecrease: previous < range.value ? () => _adjust(previous) : null,
      onIncrease: next > range.value ? () => _adjust(next) : null,
      child: Focus(
        focusNode: _focus,
        includeSemantics: false,
        onFocusChange: (focused) => setState(() => _focused = focused),
        onKeyEvent: (node, event) {
          if (event is KeyUpEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowLeft) {
            _adjust(range.value - 24 * forward);
          } else if (key == LogicalKeyboardKey.arrowRight) {
            _adjust(range.value + 24 * forward);
          } else if (key == LogicalKeyboardKey.home) {
            _adjust(range.min);
          } else if (key == LogicalKeyboardKey.end) {
            _adjust(range.max);
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeColumn,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            excludeFromSemantics: true,
            onTap: _focus.requestFocus,
            onHorizontalDragStart: (details) {
              _focus.requestFocus();
              _startX = details.globalPosition.dx;
              _startWidth = widget.range.value;
              setState(() => _dragging = true);
            },
            onHorizontalDragUpdate: (details) => widget.onChanged(
              (_startWidth + (details.globalPosition.dx - _startX) * forward)
                  .clamp(widget.range.min, widget.range.max),
            ),
            onHorizontalDragEnd: (_) => _finishDrag(),
            onHorizontalDragCancel: _finishDrag,
            child: SizedBox(
              width: widget.width,
              height: double.infinity,
              child: ColoredBox(
                color: active ? colors.raised : colors.canvas,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    VerticalDivider(
                      color: colors.divider,
                      width: 1,
                      thickness: 1,
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: active ? colors.accent : colors.outline,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const SizedBox(width: 4, height: 32),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
