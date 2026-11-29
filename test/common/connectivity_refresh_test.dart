import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fl_clash/application.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'connected Windows handovers and same-transport events verify the path',
    () {
      const wifi = [ConnectivityResult.wifi];
      const vpnWifi = [ConnectivityResult.wifi, ConnectivityResult.vpn];
      const ethernet = [ConnectivityResult.ethernet];
      const offline = [ConnectivityResult.none];
      const vpn = [ConnectivityResult.vpn];

      expect(shouldVerifyWindowsNetwork(null, wifi), isFalse);
      expect(shouldVerifyWindowsNetwork(wifi, vpnWifi), isFalse);
      expect(shouldVerifyWindowsNetwork(wifi, wifi), isTrue);
      expect(shouldVerifyWindowsNetwork(vpnWifi, offline), isFalse);
      expect(shouldVerifyWindowsNetwork(offline, vpnWifi), isTrue);
      expect(shouldVerifyWindowsNetwork(wifi, ethernet), isTrue);
      expect(shouldVerifyWindowsNetwork(vpn, wifi), isTrue);
      expect(shouldVerifyWindowsNetwork(wifi, vpn), isFalse);
    },
  );

  test('physical reconnect survives simultaneous VPN changes', () {
    const wifi = [ConnectivityResult.wifi];
    const vpnWifi = [ConnectivityResult.wifi, ConnectivityResult.vpn];
    const offline = [ConnectivityResult.none];

    expect(shouldRefreshAfterConnectivityChange(vpnWifi, offline), isTrue);
    expect(shouldRefreshAfterConnectivityChange(offline, vpnWifi), isTrue);
    expect(shouldRefreshAfterConnectivityChange(wifi, vpnWifi), isFalse);
    expect(shouldRefreshAfterConnectivityChange(vpnWifi, wifi), isFalse);
    expect(shouldRefreshAfterConnectivityChange(wifi, wifi), isTrue);
    expect(shouldRefreshAfterConnectivityChange(vpnWifi, vpnWifi), isTrue);
    expect(shouldRefreshAfterConnectivityChange(null, vpnWifi), isFalse);
    expect(shouldRefreshAfterConnectivityChange(null, wifi), isTrue);
  });
}
