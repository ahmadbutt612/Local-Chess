import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../platform.dart';
import '../version.dart';
import 'connection.dart';

/// The hosting end: a TCP server that accepts exactly one opponent, plus a UDP
/// responder/beacon so joiners can find the game without typing an IP.
///
/// A [privateGame] is never announced on the network, and joining it needs
/// the [joinCode] (contained in the QR code, or typed by hand).
class HostLink implements Link {
  HostLink({
    required this.hostName,
    required this.summary,
    this.privateGame = false,
    String? joinCode,
  }) : joinCode = joinCode ?? newJoinCode();

  final String hostName;

  /// Short description shown in joiners' game lists.
  String summary;

  final bool privateGame;

  /// Four digits. Always included in the QR code; only *required* when the
  /// game is private.
  final String joinCode;

  static String newJoinCode([Random? rng]) =>
      (rng ?? Random.secure()).nextInt(10000).toString().padLeft(4, '0');

  ServerSocket? _server;
  RawDatagramSocket? _udp;
  Timer? _beaconTimer;
  JsonConnection? _guest;
  String? _guestClientId;
  String guestName = 'Opponent';
  String? guestAppVersion;
  bool _disposed = false;

  /// Wrong join codes per IP: (count, locked until).
  final Map<String, (int, DateTime?)> _wrongCodes = {};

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
    // Private games are invisible: no answers to searches, no beacons.
    if (!privateGame) await _startDiscovery();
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
        'minV': kMinProtocolVersion,
        'appv': kAppVersion,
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

  void _refuse(JsonConnection conn, String code, String reason) {
    conn.send({
      't': 'busy',
      'code': code,
      'reason': reason,
      'appv': kAppVersion,
    });
    Timer(const Duration(milliseconds: 300), conn.close);
  }

  /// Returns null if the code is acceptable, else a refusal (code, reason).
  (String, String)? _checkJoinCode(String ip, Object? code) {
    if (!privateGame) return null;
    final (fails, until) = _wrongCodes[ip] ?? (0, null);
    if (until != null && DateTime.now().isBefore(until)) {
      return (
        'locked',
        'Too many wrong join codes. Wait a minute and try again.'
      );
    }
    if (code == joinCode) {
      _wrongCodes.remove(ip);
      return null;
    }
    // Five wrong codes from one device lock it out for a minute, so the four
    // digits can't be guessed by trying them all.
    final n = fails + 1;
    _wrongCodes[ip] = n >= 5
        ? (0, DateTime.now().add(const Duration(minutes: 1)))
        : (n, null);
    return code == null || code == ''
        ? (
            'code',
            'This game is private. Scan the QR code on the host\'s screen, '
                'or enter the join code shown there.'
          )
        : ('code', 'Wrong join code.');
  }

  void _onHello(JsonConnection conn, Map<String, dynamic> hello) {
    if (_disposed) {
      conn.close();
      return;
    }
    // Older apps (1.0.x) send no 'minV' and no 'appv'.
    if (!protocolCompatible(hello['v'], hello['minV'])) {
      final theirs = (hello['v'] as num?)?.toInt() ?? 0;
      _refuse(
          conn,
          'version',
          theirs < kProtocolVersion
              ? 'Your app is too old for this game. Update Local Chess, then join again.'
              : 'The host\'s app is too old for your version. Ask them to update Local Chess.');
      return;
    }
    final refusal = _checkJoinCode(conn.remoteAddress, hello['key']);
    if (refusal != null) {
      _refuse(conn, refusal.$1, refusal.$2);
      return;
    }
    final clientId = hello['id'] as String? ?? '';
    final current = _guest;
    final sameGuest = clientId == _guestClientId;
    final busy = (current != null && !current.isClosed && !sameGuest) ||
        (locked && !sameGuest);
    if (busy) {
      _refuse(conn, 'full', 'This game already has an opponent.');
      return;
    }
    if (current != null && !current.isClosed) current.close();
    _guest = conn;
    _guestClientId = clientId;
    guestAppVersion = hello['appv'] as String?;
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
