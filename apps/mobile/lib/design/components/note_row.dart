import 'package:flutter/material.dart';
import '../tokens.dart';

/// One labeled state of a note row ("Needs your decision", "Saved on device ·
/// Waiting to upload"). It has its own line, wraps instead of ellipsising,
/// and carries an icon so the meaning is not colour alone.
class NoteStateLine extends StatelessWidget {
  const NoteStateLine({
    required this.text,
    required this.icon,
    this.tone = OwnTone.neutral,
    super.key,
  });

  final String text;
  final IconData icon;
  final OwnTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = context.own;
    final fg = colors.foreground(tone);
    return Padding(
      padding: const EdgeInsets.only(top: OwnSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: 16, color: fg),
            ),
          ),
          const SizedBox(width: OwnSpace.s),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

/// A document row with an independently focusable menu.
class OwnNoteRowFrame extends StatelessWidget {
  const OwnNoteRowFrame({
    required this.title,
    required this.semanticLabel,
    this.excerpt,
    this.meta = const [],
    this.stateLines = const [],
    this.favorite = false,
    this.favoriteLabel,
    this.decision = false,
    this.selected = false,
    this.checked = false,
    this.icon = Icons.description_outlined,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    super.key,
  });

  final String title;
  final String? excerpt;
  final List<String> meta;
  final List<NoteStateLine> stateLines;
  final bool favorite;
  final String? favoriteLabel;
  final bool decision;
  final bool selected;
  final bool checked;
  final IconData icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.own;
    final theme = Theme.of(context).textTheme;
    final edge = decision ? colors.decision : colors.accent;
    final supportingColor = selected ? colors.onSelected : colors.textSecondary;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (favorite)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: OwnSpace.xs),
                child: Icon(
                  Icons.star_rounded,
                  size: 18,
                  color: colors.accent,
                  semanticLabel: favoriteLabel,
                ),
              ),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.titleMedium?.copyWith(
                  color: selected ? colors.onSelected : colors.text,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        if (excerpt != null && excerpt!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              excerpt!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.bodyMedium?.copyWith(color: supportingColor),
            ),
          ),
        if (meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: OwnSpace.xs),
            child: Wrap(
              spacing: OwnSpace.s,
              children: [
                for (final item in meta)
                  Text(
                    item,
                    style: theme.labelSmall?.copyWith(color: supportingColor),
                  ),
              ],
            ),
          ),
        ...stateLines,
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: OwnSpace.m, vertical: 1),
      child: LayoutBuilder(
        builder: (context, box) {
          final showIcon =
              checked ||
              (box.maxWidth >= 280 &&
                  MediaQuery.textScalerOf(context).scale(16) <= 24);
          final radius = BorderRadius.circular(selected ? 10 : 0);
          return Material(
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            color: selected ? colors.selected : Colors.transparent,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: selected || decision
                      ? BorderSide(color: edge, width: 3)
                      : BorderSide.none,
                  bottom: selected
                      ? BorderSide.none
                      : BorderSide(color: colors.divider, width: 0.5),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Semantics(
                      label: semanticLabel,
                      selected: selected,
                      button: onTap != null,
                      excludeSemantics: true,
                      onTap: onTap,
                      onLongPress: onLongPress,
                      child: GestureDetector(
                        onSecondaryTap: onSecondaryTap,
                        child: InkWell(
                          onTap: onTap,
                          onLongPress: onLongPress,
                          child: Container(
                            constraints: const BoxConstraints(
                              minHeight: OwnShape.target,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: OwnSpace.s,
                              vertical: OwnSpace.m,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (showIcon) ...[
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: checked
                                          ? colors.accent
                                          : colors.raised,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      checked ? Icons.check_rounded : icon,
                                      size: 21,
                                      color: checked
                                          ? colors.onAccent
                                          : colors.accent,
                                    ),
                                  ),
                                  const SizedBox(width: OwnSpace.m),
                                ],
                                Expanded(child: summary),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
