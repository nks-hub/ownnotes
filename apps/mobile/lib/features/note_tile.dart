import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import '../design/design.dart';
import '../l10n/app_localizations.dart';
import 'note_rows.dart';

String relativeTime(
  AppLocalizations l,
  DateTime time,
  DateTime now,
  String locale,
) {
  final age = now.difference(time);
  if (age.inMinutes < 1) return l.relNow;
  if (age.inMinutes < 60) return l.relMinutes(age.inMinutes);
  if (age.inHours < 24) return l.relHours(age.inHours);
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(time.year, time.month, time.day)).inDays;
  if (days <= 1) return l.relYesterday;
  if (days < 7) return l.relDays(days);
  return DateFormat.yMMMd(locale).format(time);
}

/// The labeled state lines of a row in priority order: decision, then
/// unavailable, then sharing.
List<NoteStateLine> noteStateLines(AppLocalizations l, NoteRow row) {
  final note = row.note;
  return [
    if (note.syncState == 'needsDecision')
      NoteStateLine(
        text: l.rowNeedsDecision,
        icon: Icons.rule,
        tone: OwnTone.decision,
      ),
    if (row.unavailable)
      NoteStateLine(
        text: l.rowUnavailable,
        icon: Icons.sync_problem_outlined,
        tone: OwnTone.error,
      ),
    if (row.missing)
      NoteStateLine(
        text: l.rowMissing,
        icon: Icons.cloud_off_outlined,
        tone: OwnTone.error,
      ),
    if (row.isIncoming)
      NoteStateLine(
        text: note.readonly ? l.rowSharedView : l.rowSharedEdit,
        icon: Icons.group_outlined,
      ),
    if (note.sharedByMe == true)
      NoteStateLine(text: l.rowSharedByYou, icon: Icons.share_outlined),
  ];
}

/// One list row: the design frame plus a visible row menu (the alternative
/// to swipe and long press) and, for an unavailable note, a Retry action.
class NoteTile extends StatelessWidget {
  const NoteTile({
    super.key,
    required this.row,
    required this.showCategory,
    required this.onTap,
    this.onLongPress,
    this.onMenu,
    this.onContextMenu,
    this.pinned = false,
    this.onRetry,
    this.selected = false,
    this.checked = false,
    this.customActions = const {},
  });

  final NoteRow row;
  final bool showCategory;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Opens the row menu; null hides the button, as in selection mode.
  final VoidCallback? onMenu;
  final ValueChanged<Offset>? onContextMenu;
  final bool pinned;
  final VoidCallback? onRetry;
  final bool selected;
  final bool checked;

  /// Screen reader alternatives to the swipe gestures.
  final Map<CustomSemanticsAction, VoidCallback> customActions;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final colors = context.own;
    final note = row.note;
    final title = row.title.isEmpty ? l.untitled : row.title;
    final meta = [
      relativeTime(
        l,
        DateTime.fromMillisecondsSinceEpoch(note.updatedAt),
        DateTime.now(),
        Localizations.localeOf(context).toString(),
      ),
      if (showCategory && note.category.isNotEmpty) note.category,
      if (row.tasksTotal > 0) l.tasksDone(row.tasksDone, row.tasksTotal),
      if (row.attachmentCount > 0) l.attachmentsCount(row.attachmentCount),
    ];
    final states = noteStateLines(l, row);
    final syncMark = switch ((note.syncState, note.uploadProblem)) {
      ('draft' || 'sending', 'locked' || 'locked_repeated') => (
        Icons.lock_outline,
        l.rowUploadLocked,
      ),
      ('sending', _) => (Icons.cloud_upload_outlined, l.rowUploading),
      ('draft', _) => (Icons.schedule, l.rowSavedWaiting),
      _ => null,
    };
    final label = [
      title,
      if (pinned) l.pinnedNote,
      if (note.favorite) l.favorite,
      if (row.excerpt.isNotEmpty) row.excerpt,
      if (syncMark != null) syncMark.$2,
      for (final s in states) s.text,
      ...meta,
    ].join('. ');
    Widget tile = OwnNoteRowFrame(
      title: title,
      titleTrailing: SizedBox(
        width: 20,
        height: 16,
        child: syncMark == null
            ? null
            : Tooltip(
                message: syncMark.$2,
                excludeFromSemantics: true,
                child: Icon(syncMark.$1, size: 15, color: colors.textSecondary),
              ),
      ),
      excerpt: row.excerpt,
      meta: meta,
      stateLines: states,
      favorite: note.favorite,
      favoriteLabel: l.favorite,
      decision: note.syncState == 'needsDecision',
      selected: selected,
      checked: checked,
      icon: pinned
          ? Icons.push_pin_outlined
          : row.isIncoming
          ? Icons.group_outlined
          : row.tasksTotal > 0
          ? Icons.checklist_rounded
          : Icons.description_outlined,
      semanticLabel: label,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onContextMenu == null ? onMenu : null,
      onSecondaryTapUp: onContextMenu == null
          ? null
          : (event) => onContextMenu!(event.globalPosition),
      trailing: onMenu == null
          ? null
          : IconButton(
              tooltip: l.rowMenu(title),
              onPressed: onMenu,
              icon: Icon(
                Icons.more_vert,
                size: 20,
                color: colors.textSecondary,
              ),
            ),
    );
    if (onRetry != null && row.unavailable) {
      tile = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tile,
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.divider)),
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: OwnSpace.s),
                child: OwnButton.text(
                  label: l.retry,
                  icon: Icons.refresh,
                  onPressed: onRetry,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return customActions.isEmpty
        ? tile
        : Semantics(customSemanticsActions: customActions, child: tile);
  }
}
