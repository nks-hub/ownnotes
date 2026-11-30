import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/platforms.dart';
import '../../l10n/app_localizations.dart';
import 'desktop_updates.dart';
import 'update_check_service.dart';
import 'update_installer_service.dart';

class DesktopUpdateHost extends ConsumerStatefulWidget {
  const DesktopUpdateHost({
    super.key,
    required this.child,
    required this.prepare,
  });
  final Widget child;
  final Future<bool> Function() prepare;

  @override
  ConsumerState<DesktopUpdateHost> createState() => _DesktopUpdateHostState();
}

class _DesktopUpdateHostState extends ConsumerState<DesktopUpdateHost> {
  int? _dismissed;
  AppLifecycleListener? _listener;

  @override
  void initState() {
    super.initState();
    if (isDesktopApp) {
      _listener = AppLifecycleListener(
        onStateChange: (state) => ref
            .read(desktopUpdatesProvider)
            .resumed(state == AppLifecycleState.resumed),
      );
    }
  }

  @override
  void dispose() {
    _listener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktopApp) return widget.child;
    final updates = ref.watch(desktopUpdatesProvider);
    final release = updates.result;
    final l = AppLocalizations.of(context)!;
    return Column(
      children: [
        if (updates.automatic &&
            release is UpdateAvailable &&
            release.buildNumber != _dismissed)
          Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: SafeArea(
              bottom: false,
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.system_update_alt),
                title: Text(l.updateAvailable(release.name)),
                onTap: () => _showUpdate(context, release, widget.prepare),
                trailing: IconButton(
                  tooltip: l.close,
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      setState(() => _dismissed = release.buildNumber),
                ),
              ),
            ),
          ),
        Expanded(child: widget.child),
      ],
    );
  }
}

class DesktopUpdatesButton extends StatelessWidget {
  const DesktopUpdatesButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!isDesktopApp) return const SizedBox.shrink();
    final l = AppLocalizations.of(context)!;
    return IconButton(
      icon: const Icon(Icons.system_update_alt),
      tooltip: l.updateCheck,
      onPressed: () => showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.updateCheck),
          content: const SingleChildScrollView(child: DesktopUpdateSettings()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.close),
            ),
          ],
        ),
      ),
    );
  }
}

class DesktopUpdateSettings extends ConsumerWidget {
  const DesktopUpdateSettings({super.key, this.prepare});
  final Future<bool> Function()? prepare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(desktopUpdatesProvider);
    final l = AppLocalizations.of(context)!;
    final result = updates.result;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          title: Text(l.updateAutomatic),
          value: updates.automatic,
          onChanged: !updates.loaded
              ? null
              : (enabled) async {
                  if (!await updates.setAutomatic(enabled) && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l.settingSaveFailed)),
                    );
                  }
                },
        ),
        ListTile(
          leading: const Icon(Icons.system_update_alt),
          title: Text(l.updateCheck),
          subtitle: switch (result) {
            UpdateUpToDate() => Text(l.updateCurrent),
            UpdateAvailable() => Text(l.updateAvailable(result.name)),
            UpdateCheckUnavailable() => Text(l.updateFailed),
            _ => null,
          },
          trailing: updates.checking
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: updates.checking
              ? null
              : () async {
                  await updates.check();
                  if (!context.mounted) return;
                  final release = updates.result;
                  if (release is UpdateAvailable) {
                    await _showUpdate(context, release, prepare);
                  }
                },
        ),
      ],
    );
  }
}

Future<void> _showUpdate(
  BuildContext context,
  UpdateAvailable release,
  Future<bool> Function()? prepare,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _InstallDialog(release, prepare),
);

class _InstallDialog extends StatefulWidget {
  const _InstallDialog(this.release, this.prepare);
  final UpdateAvailable release;
  final Future<bool> Function()? prepare;
  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  final _installer = UpdateInstallerService();
  DownloadCancellation? _cancel;
  String? _error;
  int? _percent;
  bool _started = false;
  bool _manualDownload = false;
  bool get _busy => _cancel != null;

  @override
  void dispose() {
    _cancel?.cancel();
    _installer.close();
    super.dispose();
  }

  Future<void> _openRelease() async {
    try {
      if (await launchUrl(
        widget.release.releaseUri,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // A desktop without a browser can also reject the platform call.
    }
    if (mounted) {
      setState(() => _error = AppLocalizations.of(context)!.updateFailed);
    }
  }

  Future<void> _install() async {
    if (_busy) return;
    final l = AppLocalizations.of(context)!;
    final cancel = DownloadCancellation();
    var prepared = false;
    setState(() {
      _cancel = cancel;
      _error = null;
      _percent = null;
      _manualDownload = false;
    });
    try {
      if (widget.prepare != null && !await widget.prepare!()) {
        if (mounted) setState(() => _error = l.syncSaveFailure);
        return;
      }
      if (!mounted || cancel.isCancelled) return;
      prepared = true;
      final result = await _installer.installRelease(
        widget.release,
        cancellation: cancel,
        onProgress: (received, total) {
          final percent = total == null || total <= 0
              ? null
              : 100 * received ~/ total;
          if (mounted && percent != _percent) {
            setState(() => _percent = percent);
          }
        },
      );
      if (!mounted || result is UpdateInstallCancelled) return;
      setState(() {
        _manualDownload = true;
        _started = result is UpdateInstallStarted;
        if (!_started) {
          _error = result is UpdateInstallVerificationFailed
              ? l.updateUnverified
              : l.updateInstallFailed;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = prepared ? l.updateInstallFailed : l.syncSaveFailure;
          _manualDownload = prepared;
        });
      }
    } finally {
      if (mounted) setState(() => _cancel = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final release = widget.release;
    final canInstall =
        release.installerAssetUri != null && release.sha256SumsAssetUri != null;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(l.updateAvailable(release.name)),
        content: _busy
            ? LinearProgressIndicator(
                value: _percent == null ? null : _percent! / 100,
              )
            : Text(
                _error ?? (_started ? l.updateStarted : l.updateInstallHint),
              ),
        actions: [
          if (!_busy)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l.close),
            ),
          if (_busy && defaultTargetPlatform != TargetPlatform.macOS)
            TextButton(
              onPressed: () => _cancel?.cancel(),
              child: Text(l.cancel),
            ),
          if (!_busy) ...[
            TextButton(
              onPressed: _openRelease,
              child: Text(
                _manualDownload ? l.updateManualDownload : l.updateReleaseNotes,
              ),
            ),
            if (canInstall && !_started)
              FilledButton(onPressed: _install, child: Text(l.updateInstall)),
          ],
        ],
      ),
    );
  }
}
