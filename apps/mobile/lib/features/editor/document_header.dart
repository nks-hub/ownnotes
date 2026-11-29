import 'package:flutter/material.dart';
import '../../design/design.dart';
import '../../l10n/app_localizations.dart';

class DocumentHeader extends StatelessWidget {
  const DocumentHeader({
    required this.title,
    required this.favorite,
    required this.collapsed,
    required this.onTitle,
    super.key,
  });

  final String title;
  final bool favorite;
  final bool collapsed;
  final VoidCallback onTitle;

  @override
  Widget build(BuildContext context) {
    if (collapsed) return const SizedBox.shrink();
    final l = AppLocalizations.of(context)!;
    final colors = context.own;
    final heading = title.isEmpty ? l.untitled : title;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: OwnShape.editorMeasure),
          child: Semantics(
            header: true,
            button: true,
            label: '${l.title}: $heading${favorite ? ', ${l.favorite}' : ''}',
            excludeSemantics: true,
            onTap: onTitle,
            child: InkWell(
              borderRadius: BorderRadius.circular(OwnShape.navItemRadius),
              onTap: onTitle,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: OwnShape.target),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.selected,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(9),
                        child: Icon(
                          Icons.description_outlined,
                          size: 22,
                          color: colors.onSelected,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        heading,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: OwnType.documentTitle.copyWith(
                          color: title.isEmpty
                              ? colors.textSecondary
                              : colors.text,
                        ),
                      ),
                    ),
                    if (favorite)
                      Icon(Icons.star_rounded, size: 20, color: colors.accent),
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
