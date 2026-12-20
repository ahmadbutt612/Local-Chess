import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform.dart';
import 'connection.dart';

/// The hosting end: a TCP server that accepts exactly one opponent, plus a UDP
/// responder/beacon so joiners can find the game without typing an IP.
class HostLink implements Link {
  HostLink({required this.hostName, required this.summary});

  final String hostName;

  /// Short description shown in joiners' game lists.
  String summary;

  ServerSocket? _server;
  RawDatagramSocket? _udp;
  Timer? _beaconTimer;
  JsonConnection? _guest;
  String? _guestClientId;
  String guestName = 'Opponent';
  bool _disposed = false;

  /// True once the game has started; from then on only the same guest
  /// (same client id) may (re)connect.
  bool locked = false;

  int get port => _server?.port ?? kGamePort;

  // Single-subscription so nothing is lost before the controller listens.
  final _messages = StreamController<Map<String, dynamic>>();
  final _connected = ValueNotifier<bool>(false);

  /// Fires with the guest's hello each time a guest (re)joins.
  final _joins = StreamController<GuestJoin>.broadcast();
  Stream<GuestJoin> get joins => _joins.stream;

  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;
  @override
  ValueListenable<bool> get connected => _connected;

  Future<void> start() async {
    Object? lastError;
    for (var p = kGamePort; p < kGamePort + 10; p++) {
      try {
        _server = await ServerSocket.bind(InternetAddress.anyIPv4, p);
        break;
      } catch (e) {
        lastError = e;
      }
    }
    if (_server == null) {
      throw Exception('Could not open a network port: $lastError');
    }
    _server!.listen(_onSocket, onError: (_) {});
    await _startDiscovery();
  }

  int _netGeneration = 0;
  int _beaconCount = 0;

  Future<void> _startDiscovery() async {
    _netGeneration = await NativeBridge.instance.prepareNetwork();
    await _bindUdp();
    _beaconTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      _broadcastBeacon();
    });
    _broadcastBeacon();
  }

  Future<void> _bindUdp() async {
    _udp?.close();
    _udp = null;
    try {
      final udp = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4, kDiscoveryHostPort,
          reuseAddress: true);
      if (_disposed) {
        udp.close();
        return;
      }
      udp.broadcastEnabled = true;
      udp.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = udp.receive();
        if (d == null) return;
        try {
          final msg = jsonDecode(utf8.decode(d.data));
          if (msg is Map && msg['app'] == kAppTag && msg['q'] == 'find') {
            udp.send(_beacon(), d.address, kDiscoveryClientPort);
          }
        } catch (_) {}
      });
      _udp = udp;
    } catch (e) {
      debugPrint('UDP discovery unavailable: $e');
    }
  }

  List<int> _beacon() => utf8.encode(jsonEncode({
        'app': kAppTag,
        'v': kProtocolVersion,
        'name': hostName,
        'port': port,
        'summary': summary,
        'open': !_connected.value && !locked,
      }));

  Future<void> _broadcastBeacon() async {
    if (_disposed) return;
    // Stop advertising once someone has joined.
    if (_connected.value || locked) return;
    // Reopen the UDP socket if Android's routing changed since it was opened.
    final gen = await NativeBridge.instance.prepareNetwork();
    if (_disposed) return;
    if (gen != _netGeneration || _udp == null) {
      _netGeneration = gen;
      await _bindUdp();
    }
    final udp = _udp;
    if (udp == null || _disposed) return;
    final data = _beacon();
    sendToAll(udp, data, await broadcastTargets(), kDiscoveryClientPort);
    // Every other round, also announce directly to each nearby address, for
    // networks that drop broadcasts.
    if (_beaconCount++ % 2 == 0) {
      sendToAll(udp, data, await sweepTargets(), kDiscoveryClientPort);
    }
  }

  void _onSocket(Socket socket) {
    final conn = JsonConnection(socket);
    late StreamSubscription<Map<String, dynamic>> sub;
    final helloTimeout = Timer(const Duration(seconds: 6), conn.close);
    sub = conn.messages.listen((msg) {
      if (msg['t'] != 'hello') return;
      helloTimeout.cancel();
      sub.cancel();
      _onHello(conn, msg);
    });
  }

  void _onHello(JsonConnection conn, Map<String, dynamic> hello) {
    final clientId = hello['id'] as String? ?? '';
    final current = _guest;
    final sameGuest = clientId == _guestClientId;
    final busy = (current != null && !current.isClosed && !sameGuest) ||
        (locked && !sameGuest);
    if (busy || hello['v'] != kProtocolVersion) {
      conn.send({
        't': 'busy',
        'reason': hello['v'] != kProtocolVersion
            ? 'Different app version. Update both devices.'
            : 'This game already has an opponent.',
      });
      Timer(const Duration(milliseconds: 300), conn.close);
      return;
    }
    if (current != null && !current.isClosed) current.close();
    _guest = conn;
    _guestClientId = clientId;
    guestName = (hello['name'] as String?)?.trim().isNotEmpty == true
        ? hello['name'] as String
        : 'Opponent';
    conn.messages.listen((m) {
      if (identical(_guest, conn) && !_messages.isClosed) _messages.add(m);
    });
    conn.closed.then((_) {
      if (identical(_guest, conn)) _connected.value = false;
    });
    _connected.value = true;
    _joins.add(GuestJoin(guestName, reconnect: sameGuest && locked));
  }

  @override
  void send(Map<String, dynamic> msg) => _guest?.send(msg);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _beaconTimer?.cancel();
    _udp?.close();
    _guest?.close();
    await _server?.close();
    _connected.value = false;
    _messages.close();
    await _joins.close();
  }
}

class GuestJoin {
  GuestJoin(this.name, {required this.reconnect});
  final String name;
  final bool reconnect;
}
