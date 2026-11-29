import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets the surrounding list claim diagonal drags before revealing a row action.
class _HorizontalNoteDrag extends HorizontalDragGestureRecognizer {
  _HorizontalNoteDrag() {
    onlyAcceptDragOnThreshold = true;
    dragStartBehavior = DragStartBehavior.down;
    onDown = (details) => _origin = details.globalPosition;
  }

  late Offset _origin;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final delta = lastPosition.global - _origin;
    return delta.dx.abs() >= math.max(36.0, deviceTouchSlop ?? kTouchSlop) &&
        delta.dx.abs() >= 2 * delta.dy.abs();
  }
}

class NoteSwipe extends StatefulWidget {
  const NoteSwipe({
    required this.leading,
    required this.trailing,
    required this.onLeading,
    required this.onTrailing,
    required this.child,
    super.key,
  });

  final Widget leading;
  final Widget trailing;
  final VoidCallback? onLeading;
  final VoidCallback? onTrailing;
  final Widget child;

  @override
  State<NoteSwipe> createState() => _NoteSwipeState();
}

class _NoteSwipeState extends State<NoteSwipe>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  Offset _start = Offset.zero;
  Offset _travel = Offset.zero;

  bool _leading(double dx) =>
      Directionality.of(context) == TextDirection.ltr ? dx > 0 : dx < 0;

  VoidCallback? _action(double dx) =>
      _leading(dx) ? widget.onLeading : widget.onTrailing;

  void _update(DragUpdateDetails details) {
    _travel = details.globalPosition - _start;
    final width = context.size!.width;
    _offset.value = _action(_travel.dx) == null
        ? 0
        : _travel.dx.clamp(-width, width);
  }

  void _reset() {
    if (_offset.value != 0) {
      _offset.animateTo(
        0,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  void _end(DragEndDetails _) {
    final dx = _travel.dx;
    final commitDistance = math.max(88.0, context.size!.width * .32);
    _reset();
    if (dx.abs() >= commitDistance && dx.abs() >= 2 * _travel.dy.abs()) {
      _action(dx)?.call();
    }
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    excludeFromSemantics: true,
    gestures: {
      _HorizontalNoteDrag:
          GestureRecognizerFactoryWithHandlers<_HorizontalNoteDrag>(
            _HorizontalNoteDrag.new,
            (drag) {
              drag
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                ..onStart = (details) {
                  _start = details.globalPosition;
                  _travel = Offset.zero;
                  _offset.value = 0;
                }
                ..onUpdate = _update
                ..onEnd = _end
                ..onCancel = _reset;
            },
          ),
    },
    child: ClipRect(
      child: AnimatedBuilder(
        animation: _offset,
        child: widget.child,
        builder: (context, child) => Stack(
          children: [
            if (_offset.value != 0)
              Positioned.fill(
                child: ExcludeSemantics(
                  child: _leading(_offset.value)
                      ? widget.leading
                      : widget.trailing,
                ),
              ),
            Transform.translate(offset: Offset(_offset.value, 0), child: child),
          ],
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }
}
