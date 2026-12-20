import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/net/connection.dart';

void main() {
  test('mobile data / VPN adapters are never scanned', () {
    for (final n in [
      'rmnet_data0', 'ccmni1', 'v4-rmnet_data0', 'tun0', 'Cellular', //
      'ProtonVPN', 'Tailscale', 'clat4', 'wwan0',
    ]) {
      expect(isWanInterface(n), isTrue, reason: n);
    }
    for (final n in [
      'wlan0', 'wlan1', 'swlan0', 'ap0', 'Wi-Fi', 'Ethernet', //
      'Local Area Connection* 10', 'rndis0',
    ]) {
      expect(isWanInterface(n), isFalse, reason: n);
    }
  });

  test('sweep targets stay inside local /24 networks', () async {
    final targets = await sweepTargets();
    final own = (await lanAddresses()).map((a) => a.address).toSet();
    for (final t in targets) {
      expect(own.contains(t.address), isFalse);
      final last = int.parse(t.address.split('.').last);
      expect(last, inInclusiveRange(1, 254));
    }
    expect(targets.length, lessThanOrEqualTo(3 * 254));
  });
}
