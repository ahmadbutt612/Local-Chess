import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/game_controller.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/net/connection.dart';
import 'package:local_chess/src/net/discovery.dart';
import 'package:local_chess/src/net/guest.dart';
import 'package:local_chess/src/net/host.dart';
import 'package:local_chess/src/net/join_info.dart';

import 'helpers.dart';

/// Sends a raw hello (as any app version would) and returns the host's reply.
Future<Map<String, dynamic>> rawHello(int port, Map<String, dynamic> hello) async {
  final conn = JsonConnection(await Socket.connect('127.0.0.1', port));
  final reply = conn.messages.first.timeout(const Duration(seconds: 5));
  conn.send(hello);
  final r = await reply;
  conn.close();
  return r;
}

Future<JoinRefused?> tryJoin(int port, {String? code, String id = 'g'}) async {
  final link = GuestLink(
      hosts: const ['127.0.0.1'], port: port, name: 'G', clientId: id, joinCode: code);
  try {
    await link.connect();
    await link.dispose();
    return null;
  } on JoinRefused catch (e) {
    await link.dispose();
    return e;
  }
}

void main() {
  group('QR code contents', () {
    test('round trip', () {
      final info = JoinInfo(hosts: ['192.168.43.1', '10.0.0.7'], port: 47475, code: '0042', name: 'Ahmad B');
      final uri = info.toUri();
      expect(uri, startsWith('localchess://join?'));
      final back = JoinInfo.parse(uri)!;
      expect(back.hosts, ['192.168.43.1', '10.0.0.7']);
      expect(back.port, 47475);
      expect(back.code, '0042');
      expect(back.name, 'Ahmad B');
    });

    test('anything else is rejected', () {
      expect(JoinInfo.parse('https://example.com'), isNull);
      expect(JoinInfo.parse('hello'), isNull);
      expect(JoinInfo.parse('localchess://join?ip=evil.com'), isNull);
      expect(JoinInfo.parse('localchess://join?ip=1.2.3.4&port=99999'), isNull);
      expect(JoinInfo.parse('localchess://join?ip=1.2.3.4&code=12x')!.code, isNull);
    });
  });

  // The host's game controller answers an accepted player with 'start'.
  group('private games', () {
    late HostLink host;
    late GameController hostGame;
    setUp(() async {
      host = HostLink(hostName: 'H', summary: 's', privateGame: true, joinCode: '4821');
      await host.start();
      hostGame = GameController.host(hostLink: host, setup: GameSetup(), myName: 'H');
    });
    tearDown(() => hostGame.dispose());

    test('need the join code', () async {
      final noCode = await tryJoin(host.port);
      expect(noCode?.needsCode, isTrue);
      expect(noCode?.reason, contains('private'));
      final wrong = await tryJoin(host.port, code: '1111');
      expect(wrong?.reason, 'Wrong join code.');
      expect(await tryJoin(host.port, code: '4821'), isNull);
    });

    test('too many wrong codes lock the device out', () async {
      for (var i = 0; i < 5; i++) {
        expect((await tryJoin(host.port, code: '000$i'))?.needsCode, isTrue);
      }
      final locked = await tryJoin(host.port, code: '4821');
      expect(locked?.code, 'locked');
    });

    test('are not announced on the network', () async {
      final finder = GameFinder();
      await finder.start();
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(finder.games.where((g) => g.port == host.port), isEmpty);
      finder.dispose();
    });

    test('QR joining tries the listed addresses in turn', () async {
      // 192.0.2.1 is a reserved, unreachable test address.
      final link = GuestLink(
          hosts: const ['192.0.2.1', '127.0.0.1'],
          port: host.port,
          name: 'G',
          clientId: 'q',
          joinCode: '4821');
      await link.connect();
      expect(link.host, '127.0.0.1');
      await link.dispose();
    }, timeout: const Timeout(Duration(seconds: 20)));
  });

  group('app versions', () {
    late HostLink host;
    late GameController hostGame;
    setUp(() async {
      host = HostLink(hostName: 'H', summary: 's');
      await host.start();
      hostGame = GameController.host(hostLink: host, setup: GameSetup(), myName: 'H');
    });
    tearDown(() => hostGame.dispose());

    test('a 1.0.x app (no new fields) can still join', () async {
      final r = await rawHello(host.port, {'t': 'hello', 'v': 1, 'name': 'Old', 'id': 'old'});
      expect(r['t'], 'start');
      expect(hostGame.opponentName, 'Old');
    });

    test('an app speaking only a newer protocol is told to update', () async {
      final r = await rawHello(host.port, {'t': 'hello', 'v': 9, 'minV': 9, 'name': 'New', 'id': 'n'});
      expect(r['t'], 'busy');
      expect(r['code'], 'version');
      expect(r['reason'], contains('update'));
    });

    test('a newer app that still speaks this protocol can join', () {
      expect(protocolCompatible(5, 1), isTrue);
      expect(protocolCompatible(1, null), isTrue);
      expect(protocolCompatible(5, 2), isFalse);
      expect(protocolCompatible(0, null), isFalse);
      expect(protocolCompatible(null, null), isFalse);
    });

    test('public games are announced with the app version', () async {
      final finder = GameFinder();
      await finder.start();
      await until(() => finder.games.any((g) => g.port == host.port));
      final g = finder.games.firstWhere((g) => g.port == host.port);
      expect(g.compatible, isTrue);
      expect(g.appVersion, isNotNull);
      finder.dispose();
    });
  });
}
