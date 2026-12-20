import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform.dart';
import 'connection.dart';

class FoundGame {
  FoundGame({
    required this.address,
    required this.port,
    required this.name,
    required this.summary,
    required this.open,
    required this.seen,
    this.compatible = true,
    this.appVersion,
  });
  final String address;
  final int port;
  final String name;
  final String summary;
  final bool open;
  final DateTime seen;

  /// False when the host runs an app version this one can't play with.
  final bool compatible;
  final String? appVersion;
}

/// Finds hosted games on the local network: listens for host beacons and
/// actively asks "who is hosting?" every second and a half.
class GameFinder extends ChangeNotifier {
  RawDatagramSocket? _udp;
  Timer? _timer;
  final Map<String, FoundGame> _games = {};
  String? error;

  List<FoundGame> get games {
    final list = _games.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  int _netGeneration = 0;
  int _ticks = 0;
  bool _disposed = false;

  Future<void> start() async {
    _netGeneration = await NativeBridge.instance.prepareNetwork();
    if (!await _bind()) return;
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _tick());
    _tick();
  }

  Future<bool> _bind() async {
    _udp?.close();
    _udp = null;
    try {
      final udp = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4, kDiscoveryClientPort,
          reuseAddress: true);
      if (_disposed) {
        udp.close();
        return false;
      }
      udp.broadcastEnabled = true;
      udp.listen(_onEvent);
      _udp = udp;
      if (error != null) {
        error = null;
        notifyListeners();
      }
      return true;
    } catch (e) {
      error = 'Automatic search is unavailable on this device ($e). '
          'Use "Join by IP address" instead.';
      notifyListeners();
      return false;
    }
  }

  void _onEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final d = _udp?.receive();
    if (d == null) return;
    try {
      final msg = jsonDecode(utf8.decode(d.data));
      if (msg is! Map || msg['app'] != kAppTag || msg['port'] == null) return;
      final g = FoundGame(
        address: d.address.address,
        port: (msg['port'] as num).toInt(),
        name: '${msg['name'] ?? 'Host'}',
        summary: '${msg['summary'] ?? ''}',
        open: msg['open'] != false,
        seen: DateTime.now(),
        compatible: protocolCompatible(msg['v'], msg['minV']),
        appVersion: msg['appv'] as String?,
      );
      _games['${g.address}:${g.port}'] = g;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _tick() async {
    if (_disposed) return;
    // If Android's routing changed (Wi-Fi joined/left, mobile data toggled),
    // a socket opened before the change may send to the wrong network.
    final gen = await NativeBridge.instance.prepareNetwork();
    if (_disposed) return;
    if (gen != _netGeneration || _udp == null) {
      _netGeneration = gen;
      if (!await _bind()) return;
    }
    final udp = _udp;
    if (udp == null) return;
    final query = utf8.encode(jsonEncode({'app': kAppTag, 'q': 'find'}));
    sendToAll(udp, query, await broadcastTargets(), kDiscoveryHostPort);
    // Every other round, also ask each nearby address directly, for networks
    // that drop broadcasts.
    if (_ticks++ % 2 == 0) {
      sendToAll(udp, query, await sweepTargets(), kDiscoveryHostPort);
    }
    final now = DateTime.now();
    final before = _games.length;
    _games.removeWhere(
        (_, g) => now.difference(g.seen) > const Duration(seconds: 5));
    if (_games.length != before) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _udp?.close();
    super.dispose();
  }
}
