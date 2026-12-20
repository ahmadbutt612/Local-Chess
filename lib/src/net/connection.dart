import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

const int kGamePort = 47474; // TCP: the game itself
const int kDiscoveryHostPort = 47475; // UDP: host listens for "who's there?"
const int kDiscoveryClientPort = 47476; // UDP: joiners listen for beacons
const String kAppTag = 'localchess';

/// Wire protocol version.
///
/// Different app versions must keep being able to play each other, so:
///  * Only ADD things: new optional fields and new message types. Never
///    rename, remove or change the meaning of existing ones.
///  * Every receiver ignores message types and fields it doesn't know.
///  * Bump [kProtocolVersion] only for a change older apps cannot handle, and
///    raise [kMinProtocolVersion] to the oldest version still understood.
///    Then also set "minVersion" in that release's version.json, which makes
///    older apps update before they can play.
const int kProtocolVersion = 1;
const int kMinProtocolVersion = 1;

/// Whether a peer speaking protocol [theirV] (and still understanding
/// everything down to [theirMinV]) can play with this app.
bool protocolCompatible(Object? theirV, Object? theirMinV) {
  final v = theirV is num ? theirV.toInt() : 0;
  final minV = theirMinV is num ? theirMinV.toInt() : v;
  return v >= kMinProtocolVersion && minV <= kProtocolVersion;
}

/// A newline-delimited JSON channel over a TCP socket, with a heartbeat so a
/// silently dropped Wi-Fi/hotspot link is noticed within a few seconds.
class JsonConnection {
  JsonConnection(this.socket) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _sub = socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onDone: close, onError: (_) => close());
    socket.done.catchError((_) {}).whenComplete(close);
    _heartbeat = Timer.periodic(const Duration(seconds: 2), (_) {
      if (DateTime.now().difference(_lastReceived) > _timeout) {
        close();
      } else {
        send({'t': 'ping'});
      }
    });
  }

  static const _timeout = Duration(seconds: 9);

  final Socket socket;
  late final StreamSubscription<String> _sub;
  late final Timer _heartbeat;
  DateTime _lastReceived = DateTime.now();
  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _closed = Completer<void>();
  bool _isClosed = false;

  Stream<Map<String, dynamic>> get messages => _messages.stream;
  Future<void> get closed => _closed.future;
  bool get isClosed => _isClosed;
  String get remoteAddress {
    try {
      return socket.remoteAddress.address;
    } catch (_) {
      return '?';
    }
  }

  void _onLine(String line) {
    _lastReceived = DateTime.now();
    if (line.isEmpty) return;
    try {
      final msg = jsonDecode(line);
      if (msg is Map<String, dynamic>) {
        if (msg['t'] == 'ping') return;
        _messages.add(msg);
      }
    } catch (e) {
      debugPrint('Bad message: $e');
    }
  }

  void send(Map<String, dynamic> msg) {
    if (_isClosed) return;
    try {
      socket.write('${jsonEncode(msg)}\n');
    } catch (_) {
      close();
    }
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _heartbeat.cancel();
    _sub.cancel();
    // Graceful close flushes anything still buffered (e.g. a final 'leave').
    try {
      socket.close().catchError((_) => socket);
    } catch (_) {}
    Timer(const Duration(seconds: 2), () {
      try {
        socket.destroy();
      } catch (_) {}
    });
    _messages.close();
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// What the game controller talks to: either the host's or the guest's end.
abstract class Link {
  Stream<Map<String, dynamic>> get messages;
  ValueListenable<bool> get connected;
  void send(Map<String, dynamic> msg);
  Future<void> dispose();
}

/// A link with nobody on the other end: pass and play on one device.
class LocalLink implements Link {
  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final _connected = ValueNotifier<bool>(true);

  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;
  @override
  ValueListenable<bool> get connected => _connected;
  @override
  void send(Map<String, dynamic> msg) {}
  @override
  Future<void> dispose() async {
    await _messages.close();
  }
}

/// A local IPv4 address and the name of its network adapter.
class LocalAddress {
  LocalAddress(this.address, this.interfaceName);
  final String address;
  final String interfaceName;

  /// Rough guess at how likely this is the LAN/hotspot address people need.
  int get rank {
    if (address.startsWith('192.168.')) return 0;
    if (address.startsWith('10.')) return 1;
    if (address.startsWith('172.')) return 2;
    return 3;
  }
}

Future<List<LocalAddress>> localAddresses() async {
  try {
    final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4, includeLoopback: false);
    final result = <LocalAddress>[];
    for (final i in ifaces) {
      for (final a in i.addresses) {
        if (a.isLoopback || a.address.startsWith('169.254.')) continue;
        result.add(LocalAddress(a.address, i.name));
      }
    }
    result.sort((a, b) => a.rank.compareTo(b.rank));
    return result;
  } catch (_) {
    return [];
  }
}

/// Adapters that lead to the internet rather than to nearby devices: mobile
/// data, VPNs and tunnels. Never scanned, so no mobile data is spent on it.
bool isWanInterface(String name) {
  final n = name.toLowerCase();
  const prefixes = [
    'rmnet', 'ccmni', 'pdp', 'clat', 'v4-', 'tun', 'ppp', 'wwan', 'seth', //
    'dummy', 'ipsec', 'utun', 'wg', 'radio', 'usb_rmnet', 'qmi',
  ];
  if (prefixes.any(n.startsWith)) return true;
  return n.contains('vpn') ||
      n.contains('cellular') ||
      n.contains('mobile') ||
      n.contains('tailscale') ||
      n.contains('zerotier');
}

bool _isPrivateIpv4(String ip) {
  final p = ip.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((x) => x == null)) return false;
  final a = p[0]!, b = p[1]!;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

/// Local addresses on Wi-Fi / hotspot / Ethernet adapters (the ones another
/// player could be on).
Future<List<LocalAddress>> lanAddresses() async => (await localAddresses())
    .where((a) => !isWanInterface(a.interfaceName) && _isPrivateIpv4(a.address))
    .toList();

/// Broadcast targets: the global broadcast plus each LAN adapter's /24
/// broadcast (needed when a phone is the hotspot, where 255.255.255.255 may
/// not leave through the hotspot interface).
Future<List<InternetAddress>> broadcastTargets() async {
  final targets = <String>{'255.255.255.255'};
  for (final a in await lanAddresses()) {
    final p = a.address.split('.');
    if (p.length == 4) targets.add('${p[0]}.${p[1]}.${p[2]}.255');
  }
  return targets.map(InternetAddress.new).toList();
}

/// Every other address in each LAN adapter's /24, for direct (unicast)
/// discovery. Some phones drop broadcasts on a hotspot without internet, but
/// a packet addressed to one device still gets through. Hotspots use /24
/// networks (Android, Windows) or smaller (iPhone), so this covers them.
Future<List<InternetAddress>> sweepTargets({int maxSubnets = 3}) async {
  final own = <String>{};
  final subnets = <String>[];
  for (final a in await lanAddresses()) {
    own.add(a.address);
    final p = a.address.split('.');
    if (p.length != 4) continue;
    final prefix = '${p[0]}.${p[1]}.${p[2]}';
    if (!subnets.contains(prefix)) subnets.add(prefix);
  }
  final targets = <InternetAddress>[];
  for (final prefix in subnets.take(maxSubnets)) {
    for (var i = 1; i < 255; i++) {
      final ip = '$prefix.$i';
      if (!own.contains(ip)) targets.add(InternetAddress(ip));
    }
  }
  return targets;
}

/// Sends [data] to every target, ignoring per-address failures (an
/// unreachable address must not stop the rest).
void sendToAll(RawDatagramSocket udp, List<int> data,
    Iterable<InternetAddress> targets, int port) {
  for (final t in targets) {
    try {
      udp.send(data, t, port);
    } catch (_) {}
  }
}
