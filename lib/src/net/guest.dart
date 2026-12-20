import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform.dart';
import '../version.dart';
import 'connection.dart';

/// The host said no. [code] is 'full', 'version', 'code' (join code missing
/// or wrong), 'locked' (too many wrong codes) or null (older host apps).
class JoinRefused implements Exception {
  JoinRefused(this.reason, {this.code});
  final String reason;
  final String? code;
  bool get needsCode => code == 'code';
  bool get needsUpdate => code == 'version' || reason.contains('version');
  @override
  String toString() => reason;
}

/// The joining end. Keeps reconnecting on its own if the link drops.
class GuestLink implements Link {
  GuestLink({
    required List<String> hosts,
    required this.port,
    required this.name,
    required this.clientId,
    this.joinCode,
  })  : assert(hosts.isNotEmpty),
        _hosts = List.of(hosts),
        _host = hosts.first;

  final List<String> _hosts;
  String _host;
  final int port;
  final String name;
  final String clientId;
  final String? joinCode;

  /// The address that answered (the first one that did, when a QR code listed
  /// several).
  String get host => _host;

  JsonConnection? _conn;
  bool _disposed = false;
  bool _reconnecting = false;

  // Single-subscription: buffers everything (including the host's first
  // 'start') until the game controller starts listening.
  final _messages = StreamController<Map<String, dynamic>>();
  final _connected = ValueNotifier<bool>(false);

  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;
  @override
  ValueListenable<bool> get connected => _connected;

  /// Connects and waits for the host's first reply. With several candidate
  /// addresses (from a QR code) they are tried in order. Throws [JoinRefused],
  /// [SocketException] or [TimeoutException].
  Future<void> connect() async {
    Object? lastError;
    for (final h in _hosts) {
      if (_disposed) return;
      try {
        await _openAndAttach(h, const Duration(seconds: 8),
            connectTimeout: Duration(seconds: _hosts.length > 1 ? 3 : 5));
        _host = h;
        return;
      } on JoinRefused {
        rethrow; // the host was reached and answered: don't try the others
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const SocketException('No address to connect to');
  }

  Future<void> _openAndAttach(String host, Duration answerTimeout,
      {Duration connectTimeout = const Duration(seconds: 5)}) async {
    // Android: route through the Wi-Fi the host is on, even if that Wi-Fi has
    // no internet and mobile data is on.
    await NativeBridge.instance.prepareNetwork(host);
    final socket = await Socket.connect(host, port, timeout: connectTimeout);
    final conn = JsonConnection(socket);
    final first = Completer<Map<String, dynamic>>();
    conn.messages.listen((m) {
      if (!first.isCompleted) {
        first.complete(m);
        if (m['t'] == 'busy') return;
      }
      if (identical(_conn, conn) && !_messages.isClosed) _messages.add(m);
    });
    conn.closed.then((_) {
      if (!first.isCompleted) {
        first.completeError(const SocketException('Connection closed'));
      }
    });
    conn.send({
      't': 'hello',
      'v': kProtocolVersion,
      'minV': kMinProtocolVersion,
      'appv': kAppVersion,
      'name': name,
      'id': clientId,
      if (joinCode != null && joinCode!.isNotEmpty) 'key': joinCode,
    });
    final Map<String, dynamic> msg;
    try {
      msg = await first.future.timeout(answerTimeout);
    } catch (e) {
      conn.close();
      if (e is TimeoutException) {
        throw TimeoutException('The host did not answer.');
      }
      rethrow;
    }
    if (msg['t'] == 'busy') {
      conn.close();
      throw JoinRefused(msg['reason'] as String? ?? 'Game is full.',
          code: msg['code'] as String?);
    }
    if (_disposed) {
      conn.close();
      return;
    }
    _conn = conn;
    _connected.value = true;
    if (!_messages.isClosed) _messages.add(msg);
    conn.closed.then((_) {
      if (!identical(_conn, conn)) return;
      _connected.value = false;
      _reconnectLoop();
    });
  }

  Future<void> _reconnectLoop() async {
    if (_reconnecting) return;
    _reconnecting = true;
    while (!_disposed && !_connected.value) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_disposed) break;
      try {
        await _openAndAttach(_host, const Duration(seconds: 6));
      } catch (_) {
        // keep trying until the player leaves
      }
    }
    _reconnecting = false;
  }

  /// Simulates a dropped network link (tests).
  @visibleForTesting
  void debugDropConnection() => _conn?.close();

  @override
  void send(Map<String, dynamic> msg) => _conn?.send(msg);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _conn?.close();
    _connected.value = false;
    _messages.close();
  }
}
