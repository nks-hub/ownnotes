import 'package:flutter/material.dart';
import '../../design/design.dart';
import '../../l10n/app_localizations.dart';
import 'search_filters.dart';

/// Quick filters scroll together so the list stays visible above the keyboard.
class FilterRow extends StatelessWidget {
  const FilterRow({
    required this.filters,
    required this.onChanged,
    this.scopeLabel,
    this.onClearScope,
    super.key,
  });

  final NoteFilters filters;
  final ValueChanged<NoteFilters> onChanged;

  /// Name of the category or destination the search is limited to.
  final String? scopeLabel;
  final VoidCallback? onClearScope;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final active = !filters.isEmpty;
    final colors = context.own;
    Widget chip(String label, bool value, NoteFilters Function(bool) apply) =>
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: value ? colors.accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: FilterChip(
            label: Text(label),
            selected: value,
            showCheckmark: false,
            onSelected: (v) => onChanged(apply(v)),
            backgroundColor: Colors.transparent,
            selectedColor: Colors.transparent,
            side: BorderSide.none,
            padding: EdgeInsets.zero,
            labelPadding: const EdgeInsets.symmetric(horizontal: OwnSpace.s),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            labelStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: value ? colors.accent : colors.textSecondary,
              fontWeight: value ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(
        OwnSpace.m,
        0,
        OwnSpace.m,
        OwnSpace.xs,
      ),
      child: Row(
        spacing: OwnSpace.xs,
        children: [
          if (scopeLabel != null)
            InputChip(
              avatar: const Icon(Icons.folder_outlined),
              label: Text(scopeLabel!),
              onDeleted: onClearScope,
              deleteButtonTooltipMessage: l.clearFilters,
            ),
          chip(
            l.favorites,
            filters.favorites,
            (v) => filters.copyWith(favorites: v),
          ),
          chip(
            l.filterTasks,
            filters.unfinishedTasks,
            (v) => filters.copyWith(unfinishedTasks: v),
          ),
          chip(
            l.filterAttachments,
            filters.attachments,
            (v) => filters.copyWith(attachments: v),
          ),
          if (active)
            TextButton(
              onPressed: () => onChanged(NoteFilters.none),
              child: Text(l.clearFilters),
            ),
        ],
      ),
    );
  }
}
