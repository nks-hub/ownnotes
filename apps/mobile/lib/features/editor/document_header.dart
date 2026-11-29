import 'package:flutter/material.dart';
import '../../design/design.dart';
import '../../l10n/app_localizations.dart';

class DesktopDocumentTitle extends StatelessWidget {
  const DesktopDocumentTitle({
    required this.title,
    required this.category,
    required this.favorite,
    required this.onTitle,
    required this.onCategory,
    super.key,
  });

  final String title;
  final String category;
  final bool favorite;
  final VoidCallback onTitle;
  final VoidCallback onCategory;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final heading = title.isEmpty ? l.untitled : title;
    final path = category.isEmpty ? l.uncategorised : category;
    final colors = context.own;
    return LayoutBuilder(
      builder: (context, constraints) {
        final showPath =
            constraints.maxWidth >
            360 * (MediaQuery.textScalerOf(context).scale(16) / 16);
        return Row(
          children: [
            Flexible(
              flex: 3,
              child: Semantics(
                header: true,
                button: true,
                label:
                    '${l.title}: $heading${favorite ? ', ${l.favorite}' : ''}',
                onTap: onTitle,
                excludeSemantics: true,
                child: Tooltip(
                  message: heading,
                  child: InkWell(
                    onTap: onTitle,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 36),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (favorite) ...[
                            Icon(
                              Icons.star_rounded,
                              size: 16,
                              color: colors.accent,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(
                              heading,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (showPath) ...[
              const SizedBox(width: 12),
              Flexible(
                flex: 2,
                child: TextButton.icon(
                  onPressed: onCategory,
                  icon: const Icon(Icons.folder_outlined, size: 16),
                  label: Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.textSecondary,
                  ),
                ),
              ),
            ] else if (constraints.maxWidth >= 104)
              Semantics(
                container: true,
                button: true,
                label: '${l.category}: $path',
                onTap: onCategory,
                excludeSemantics: true,
                child: IconButton(
                  tooltip: '${l.category}: $path',
                  onPressed: onCategory,
                  icon: const Icon(Icons.folder_outlined, size: 16),
                ),
              ),
          ],
        );
      },
    );
  }
}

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
            container: true,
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
