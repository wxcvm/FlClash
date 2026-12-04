import 'package:fl_clash/application.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/rust_api.dart' show NetworkState;

void main() {
  const wifi = NetworkState(wifi: true, vpn: false);
  const wifiVpn = NetworkState(wifi: true, vpn: true);
  const wiredOrOffline = NetworkState(wifi: false, vpn: false);
  const vpnOnly = NetworkState(wifi: false, vpn: true);

  test(
    'native Windows network notifications verify even an unchanged snapshot',
    () {
      expect(shouldVerifyWindowsNetwork(null, wifi), isFalse);
      expect(shouldVerifyWindowsNetwork(wifi, wifi), isTrue);
      expect(
        shouldVerifyWindowsNetwork(wiredOrOffline, wiredOrOffline),
        isTrue,
      );
      expect(shouldVerifyWindowsNetwork(wiredOrOffline, wifi), isTrue);
    },
  );

  test('only a VPN toggle without a Wi-Fi change is filtered', () {
    expect(shouldRefreshAfterConnectivityChange(wifi, wifiVpn), isFalse);
    expect(shouldRefreshAfterConnectivityChange(wifiVpn, wifi), isFalse);
    expect(
      shouldRefreshAfterConnectivityChange(wiredOrOffline, wifiVpn),
      isTrue,
    );
    expect(shouldRefreshAfterConnectivityChange(vpnOnly, wifi), isTrue);
    expect(shouldRefreshAfterConnectivityChange(null, vpnOnly), isFalse);
    expect(shouldRefreshAfterConnectivityChange(null, wifi), isTrue);
  });
}
