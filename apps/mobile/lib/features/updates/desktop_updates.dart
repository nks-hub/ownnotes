import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platforms.dart';
import 'update_check_service.dart';

final desktopUpdatesProvider = ChangeNotifierProvider(
  (ref) => DesktopUpdates(),
);

class DesktopUpdates extends ChangeNotifier {
  DesktopUpdates() {
    if (isDesktopApp) unawaited(_load());
  }

  final _prefs = SharedPreferencesAsync();
  final _preferenceKey = 'desktop.automaticUpdateChecks';
  Timer? _timer;
  UpdateCheckService? _service;
  Future<void>? _pending;
  DateTime? _next;
  bool _disposed = false;
  bool active = true;
  bool automatic = false;
  bool loaded = false;
  UpdateCheckResult? result;
  bool get checking => _pending != null;

  Future<void> _load() async {
    try {
      automatic = await _prefs.getBool(_preferenceKey) ?? false;
    } catch (_) {
      automatic = false;
    }
    if (_disposed) return;
    loaded = true;
    notifyListeners();
    _schedule();
  }

  Future<bool> setAutomatic(bool enabled) async {
    try {
      await _prefs.setBool(_preferenceKey, enabled);
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    automatic = enabled;
    notifyListeners();
    _schedule();
    return true;
  }

  void resumed(bool foreground) {
    active = foreground;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!loaded || !automatic || !active || _disposed || checking) return;
    final until = _next?.difference(DateTime.now()) ?? Duration.zero;
    _timer = Timer(until.isNegative ? Duration.zero : until, check);
  }

  Future<void> check() {
    final existing = _pending;
    if (existing != null) return existing;
    _timer?.cancel();
    final job = _run();
    _pending = job;
    notifyListeners();
    return job;
  }

  Future<void> _run() async {
    UpdateCheckResult latest;
    try {
      final info = await PackageInfo.fromPlatform();
      if (_disposed) return;
      _service = UpdateCheckService(currentBuild: info.buildNumber);
      latest = await _service!.check();
    } catch (_) {
      latest = const UpdateCheckUnavailable();
    } finally {
      _service?.close();
      _service = null;
      _pending = null;
    }
    if (_disposed) return;
    result = latest;
    final wait = latest is UpdateCheckUnavailable
        ? latest.retryAfter ?? updateRetryInterval
        : updateCheckInterval;
    _next = DateTime.now().add(wait);
    notifyListeners();
    _schedule();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _service?.close();
    super.dispose();
  }
}
