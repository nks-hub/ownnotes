import 'package:flutter/material.dart';

import '../core/platforms.dart';

/// One draggable thumb and one controller per scrolling panel.
class PanelScrollbar extends StatefulWidget {
  const PanelScrollbar({required this.builder, this.controller, super.key});

  final Widget Function(ScrollController controller) builder;
  final ScrollController? controller;

  @override
  State<PanelScrollbar> createState() => _PanelScrollbarState();
}

class _PanelScrollbarState extends State<PanelScrollbar> {
  ScrollController? _owned;

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller ?? (_owned ??= ScrollController());
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: controller,
        interactive: true,
        thumbVisibility:
            isDesktopApp || MediaQuery.sizeOf(context).width >= 600,
        child: widget.builder(controller),
      ),
    );
  }
}
