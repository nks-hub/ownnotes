import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:notes_store/notes_store.dart';
import '../../data/runtime.dart';
import '../../design/design.dart';
import '../../l10n/app_localizations.dart';
import '../recovery.dart';
import 'providers.dart';

/// Localized reason of a stored sync problem code.
String syncReason(String problem, AppLocalizations l) => switch (problem) {
  'offline' => l.reasonOffline,
  'auth' => l.reasonAuth,
  'locked' => l.reasonLocked,
  'locked_repeated' => l.reasonRepeatedLock,
  'storage_full' => l.reasonStorageFull,
  _ => l.reasonServer,
};

String _clock(BuildContext context, DateTime time) =>
    DateFormat.Hm(Localizations.localeOf(context).toString()).format(time);

/// Problems with actions that need to stay visible in the notebook.
class NotebookStatusArea extends StatelessWidget {
  const NotebookStatusArea({
    required this.status,
    required this.reauthRequired,
    required this.saveFailures,
    required this.attentionShown,
    required this.onSyncNow,
    required this.onSignIn,
    required this.onOpenAttention,
    super.key,
  });

  final AccountSyncStatus status;
  final bool reauthRequired;

  /// Notes the editor could not keep on this device.
  final int saveFailures;

  /// The list already is Needs attention, so its banners would repeat it.
  final bool attentionShown;
  final VoidCallback onSyncNow;
  final VoidCallback onSignIn;
  final VoidCallback onOpenAttention;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final banners = <Widget>[];
    if (reauthRequired || status.problem == 'auth') {
      banners.add(
        SyncStatusLine(
          SyncPresentation(
            kind: SyncKind.authFailure,
            text: l.syncAuthFailure,
            actions: [SyncAction(l.signInAgain, onSignIn)],
          ),
        ),
      );
    }
    if (status.decisions > 0 && !attentionShown) {
      banners.add(
        SyncStatusLine(
          SyncPresentation(
            kind: SyncKind.conflict,
            text: l.conflictsCount(status.decisions),
            actions: [SyncAction(l.needsAttention, onOpenAttention)],
          ),
        ),
      );
    }
    if (saveFailures > 0 && !attentionShown) {
      banners.add(
        SyncStatusLine(
          SyncPresentation(
            kind: SyncKind.localWriteFailure,
            text: l.syncSaveFailure,
            actions: [SyncAction(l.needsAttention, onOpenAttention)],
          ),
        ),
      );
    }
    if (status.failedDeletions > 0 && !attentionShown) {
      banners.add(
        OwnBanner(
          tone: OwnTone.error,
          icon: Icons.delete_outline,
          message: l.deletionsFailed(status.failedDeletions),
          actions: [
            OwnButton.secondary(
              label: l.reviewItems,
              onPressed: onOpenAttention,
            ),
          ],
        ),
      );
    }
    final problem = status.problem;
    if (problem != null &&
        !const {
          'auth',
          'offline',
          'locked',
          'locked_repeated',
        }.contains(problem)) {
      banners.add(
        OwnBanner(
          tone: OwnTone.error,
          icon: Icons.cloud_off_outlined,
          message: syncReason(problem, l),
          actions: [OwnButton.secondary(label: l.retry, onPressed: onSyncNow)],
        ),
      );
    }

    return AnimatedSize(
      duration: OwnMotion.of(context, OwnMotion.inlineExpand),
      alignment: Alignment.topCenter,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: banners.take(2).toList(),
      ),
    );
  }
}

/// Sync activity stays in a fixed slot beside the account name.
class AccountSubtitle extends StatelessWidget {
  const AccountSubtitle({
    required this.name,
    required this.status,
    required this.busy,
    required this.downloaded,
    required this.attention,
    required this.onTap,
    super.key,
  });

  final String name;
  final AccountSyncStatus? status;
  final bool busy;
  final int downloaded;
  final bool attention;
  final VoidCallback onTap;

  (IconData, String)? _indicator(AppLocalizations l) {
    final s = status;
    if (attention) return (Icons.error_outline, l.needsAttention);
    if (s == null) return null;
    if (s.problem == 'offline') {
      return (
        Icons.cloud_off_outlined,
        s.pendingUploads == 0 ? l.syncOfflineShort : l.syncOffline,
      );
    }
    final problem = s.problem;
    if (problem == 'locked' || problem == 'locked_repeated') {
      return (Icons.lock_outline, syncReason(problem!, l));
    }
    if (problem != null) return (Icons.error_outline, syncReason(problem, l));
    if (s.pendingUploads > 0) {
      return busy
          ? (Icons.cloud_upload_outlined, l.syncUploading(s.pendingUploads))
          : (Icons.schedule, l.syncSavedWaiting(s.pendingUploads));
    }
    if (busy) {
      return (
        Icons.sync,
        s.lastCheckedAt == null && downloaded > 0
            ? l.downloadingBody(downloaded)
            : l.checkingForUpdates,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final colors = context.own;
    final style = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.textSecondary);
    final indicator = _indicator(l);
    final label = l.accountSyncHint(name);
    return Semantics(
      button: true,
      label: label,
      value: indicator?.$2,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: indicator?.$2 ?? label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(OwnShape.compactRadius),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                const SizedBox(width: OwnSpace.s),
                SizedBox.square(
                  dimension: 14,
                  child: indicator == null
                      ? null
                      : Icon(
                          indicator.$1,
                          size: 14,
                          color: indicator.$1 == Icons.error_outline
                              ? colors.error
                              : colors.textSecondary,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Uploads, downloads, decisions and deletions, each on its own, so one
/// failed note does not hide the rest (spec 4.4).
Future<void> showSyncDetails(
  BuildContext context, {
  required String accountId,
  required VoidCallback onSyncNow,
  required VoidCallback onOpenAttention,
}) {
  final l = AppLocalizations.of(context)!;
  return showOwnSheet<void>(
    context: context,
    title: l.syncDetails,
    builder: (sheet) => _SyncDetails(
      accountId: accountId,
      onRecover: (note) {
        Navigator.of(sheet).pop();
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => RecoveryScreen(note: note, onCopied: onSyncNow),
          ),
        );
      },
      onSyncNow: () {
        Navigator.of(sheet).pop();
        onSyncNow();
      },
      onOpenAttention: () {
        Navigator.of(sheet).pop();
        onOpenAttention();
      },
    ),
  );
}

class _SyncDetails extends ConsumerWidget {
  const _SyncDetails({
    required this.accountId,
    required this.onRecover,
    required this.onSyncNow,
    required this.onOpenAttention,
  });
  final String accountId;
  final ValueChanged<LocalNote> onRecover;
  final VoidCallback onSyncNow;
  final VoidCallback onOpenAttention;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final s = ref.watch(syncStatusProvider(accountId)).valueOrNull;
    final notes =
        ref.watch(notesProvider(accountId)).valueOrNull ?? const <LocalNote>[];
    if (s == null) return const SizedBox(height: OwnShape.target);
    final checked = s.lastCheckedAt;
    final problem = s.downloadProblem;
    final downloads = [
      if (problem != null)
        syncReason(problem, l)
      else if (checked == null)
        l.downloadsNever
      else
        l.syncUpToDate(_clock(context, checked)),
      if (s.unreadable > 0) l.downloadsUnreadable(s.unreadable),
      if (s.missing > 0) l.downloadsMissing(s.missing),
    ];
    final deletions = [
      if (s.pendingDeletions - s.failedDeletions > 0)
        l.deletionsWaiting(s.pendingDeletions - s.failedDeletions),
      if (s.failedDeletions > 0) l.deletionsFailed(s.failedDeletions),
      if (s.pendingDeletions == 0) l.deletionsNone,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(
          icon: Icons.cloud_upload_outlined,
          title: l.sheetUploads,
          lines: [
            if (s.pendingUploads > 0)
              l.syncSavedWaiting(s.pendingUploads)
            else
              l.uploadsNone,
          ],
          children: [
            for (final note in notes)
              if ((note.syncState == 'draft' || note.syncState == 'sending') &&
                  note.uploadProblem != null)
                Padding(
                  padding: const EdgeInsets.only(top: OwnSpace.s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        note.title.isEmpty ? l.untitled : note.title,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(syncReason(note.uploadProblem!, l)),
                      if (note.canCopyLockedUpload)
                        TextButton(
                          onPressed: () => onRecover(note),
                          child: Text(l.recSaveAsNew),
                        ),
                    ],
                  ),
                ),
          ],
        ),
        _Section(
          icon: Icons.cloud_download_outlined,
          title: l.sheetDownloads,
          lines: downloads,
        ),
        _Section(
          icon: Icons.rule,
          title: l.sheetDecisions,
          lines: [
            if (s.decisions > 0)
              l.conflictsCount(s.decisions)
            else
              l.decisionsNone,
          ],
        ),
        _Section(
          icon: Icons.delete_outline,
          title: l.sheetDeletions,
          lines: deletions,
        ),
        const SizedBox(height: OwnSpace.m),
        OwnActionBar(
          actions: [
            OwnButton.primary(
              label: l.syncNow,
              icon: Icons.sync,
              onPressed: onSyncNow,
            ),
            if (s.needsAttention > 0)
              OwnButton.secondary(
                label: l.needsAttention,
                icon: Icons.error_outline,
                onPressed: onOpenAttention,
              ),
          ],
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.lines,
    this.children = const [],
  });
  final IconData icon;
  final String title;
  final List<String> lines;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final colors = context.own;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OwnSpace.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, color: colors.textSecondary)),
          const SizedBox(width: OwnSpace.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: theme.titleSmall),
                ),
                for (final line in lines)
                  Text(
                    line,
                    style: theme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ...children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
