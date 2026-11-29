import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';

/// The analytics SDK listens for connectivity even when a Linux installation
/// uses systemd-networkd or another service instead of NetworkManager.
Future<void> configureLinuxConnectivity() async {
  if (!Platform.isLinux) return;
  try {
    await ConnectivityPlatform.instance.checkConnectivity().timeout(
      const Duration(seconds: 2),
    );
  } catch (_) {
    ConnectivityPlatform.instance = _InterfaceConnectivity();
  }
}

class _InterfaceConnectivity extends ConnectivityPlatform {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    try {
      final interfaces = await NetworkInterface.list();
      return [
        interfaces.isEmpty ? ConnectivityResult.none : ConnectivityResult.other,
      ];
    } on SocketException {
      // No interface information is available. Let the HTTP transport decide.
      return [ConnectivityResult.other];
    }
  }

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged async* {
    yield await checkConnectivity();
    yield* Stream.periodic(
      const Duration(seconds: 30),
    ).asyncMap((_) => checkConnectivity());
  }
}
