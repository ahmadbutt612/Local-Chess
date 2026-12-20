import 'dart:async';

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/game_controller.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/net/guest.dart';
import 'package:local_chess/src/net/host.dart';

Future<void> until(bool Function() cond,
    {Duration timeout = const Duration(seconds: 8)}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > timeout) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class Pair {
  Pair(this.host, this.guest, this.guestLink);
  final GameController host;
  final GameController guest;
  final GuestLink guestLink;

  GameController get white =>
      host.myColor == dc.Side.white ? host : guest;
  GameController get black =>
      host.myColor == dc.Side.black ? host : guest;

  Future<void> dispose() async {
    host.dispose();
    guest.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<Pair> connect(GameSetup setup) async {
  final hostLink = HostLink(hostName: 'Hosty', summary: setup.describe());
  await hostLink.start();
  final host =
      GameController.host(hostLink: hostLink, setup: setup, myName: 'Hosty');
  final guestLink = GuestLink(
      host: '127.0.0.1',
      port: hostLink.port,
      name: 'Guesty',
      clientId: 'guest-1');
  await guestLink.connect();
  final guest = GameController.guest(link: guestLink, myName: 'Guesty');
  await until(() => host.hasGame && guest.hasGame);
  return Pair(host, guest, guestLink);
}

bool play(GameController c, String uci) =>
    c.playUserMove(cg.Move.fromUci(uci));

void main() {
  test('host and guest play a game to checkmate over TCP', () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    expect(p.host.myColor, dc.Side.white);
    expect(p.guest.myColor, dc.Side.black);
    expect(p.guest.opponentName, 'Hosty');
    expect(p.host.opponentName, 'Guesty');

    // Wrong side cannot move.
    expect(play(p.black, 'e7e5'), isFalse);

    for (final (side, uci) in [
      ('w', 'f2f3'),
      ('b', 'e7e5'),
      ('w', 'g2g4'),
      ('b', 'd8h4'),
    ]) {
      final mover = side == 'w' ? p.white : p.black;
      final other = side == 'w' ? p.black : p.white;
      final before = other.moves.length;
      expect(play(mover, uci), isTrue, reason: uci);
      await until(() => other.moves.length == before + 1);
    }
    await until(() => p.host.isOver && p.guest.isOver);
    expect(p.host.result!.reason, EndReason.checkmate);
    expect(p.guest.result!.winner, dc.Side.black);
    expect(p.white.sans, ['f3', 'e5', 'g4', 'Qh4#']);
    expect(p.black.sans, p.white.sans);
    await p.dispose();
  });

  test('resign, then rematch swaps colours', () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.black));
    expect(p.host.myColor, dc.Side.black);
    expect(play(p.guest, 'e2e4'), isTrue);
    await until(() => p.host.moves.length == 1);
    expect(play(p.host, 'e7e5'), isTrue);
    await until(() => p.guest.moves.length == 2);

    p.guest.resign();
    await until(() => p.host.isOver);
    expect(p.host.result!.winner, dc.Side.black);
    expect(p.host.result!.reason, EndReason.resign);

    p.guest.offerRematch();
    await until(() => p.host.rematchByOpponent);
    p.host.offerRematch();
    await until(() =>
        p.guest.info!.number == 2 && !p.guest.isOver && !p.host.isOver);
    expect(p.host.myColor, dc.Side.white);
    expect(p.guest.myColor, dc.Side.black);
    expect(p.guest.moves, isEmpty);
    await p.dispose();
  });

  test('draw offer and acceptance', () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    play(p.host, 'g1f3');
    await until(() => p.guest.moves.length == 1);
    play(p.guest, 'g8f6');
    await until(() => p.host.moves.length == 2);
    p.host.offerDraw();
    await until(() => p.guest.drawOfferedByOpponent);
    p.guest.acceptDraw();
    await until(() => p.host.isOver);
    expect(p.host.result!.reason, EndReason.agreement);
    expect(p.host.result!.winner, isNull);
    await p.dispose();
  });

  test('clocks: increment is added and a flag ends the game', () async {
    final p = await connect(GameSetup(
      colorChoice: ColorChoice.white,
      hostTime: const TimeControl(1500, 0),
      guestTime: const TimeControl(60000, 2000),
    ));
    expect(p.host.info!.whiteTime.baseMs, 1500);
    play(p.host, 'e2e4');
    await until(() => p.guest.moves.length == 1);
    play(p.guest, 'e7e5'); // clocks start now (after both first moves)
    await until(() => p.host.moves.length == 2);
    expect(p.host.clockRunning, dc.Side.white);
    play(p.host, 'g1f3');
    await until(() => p.guest.moves.length == 3);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    play(p.guest, 'b8c6');
    await until(() => p.host.moves.length == 4);
    // Black spent ~200 ms and got +2 s.
    expect(p.host.remainingMs(dc.Side.black), greaterThan(61000));
    // White has < 1.5 s and does nothing: flag falls.
    await until(() => p.host.isOver && p.guest.isOver,
        timeout: const Duration(seconds: 5));
    expect(p.guest.result!.reason, EndReason.timeout);
    expect(p.guest.result!.winner, dc.Side.black);
    await p.dispose();
  });

  test('guest reconnects after the link drops and state is restored',
      () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    play(p.host, 'd2d4');
    await until(() => p.guest.moves.length == 1);
    p.guestLink.debugDropConnection();
    await until(() => !p.host.connected && !p.guest.connected);
    // The board is locked while disconnected.
    expect(play(p.guest, 'd7d5'), isFalse);
    await until(() => p.host.connected && p.guest.connected,
        timeout: const Duration(seconds: 10));
    await until(() => p.guest.moves.length == 1);
    expect(play(p.guest, 'd7d5'), isTrue);
    await until(() => p.host.moves.length == 2);
    expect(p.host.sans, ['d4', 'd5']);
    await p.dispose();
  });

  test('a third device is refused while a game is running', () async {
    final p = await connect(GameSetup());
    final intruder = GuestLink(
        host: '127.0.0.1',
        port: p.host.hostLink!.port,
        name: 'Intruder',
        clientId: 'other');
    await expectLater(intruder.connect(), throwsA(isA<JoinRefused>()));
    await intruder.dispose();
    await p.dispose();
  });

  test('Chess960-style castling by moving the king onto the rook', () async {
    // King b1, rooks a1/g1, empty squares between: O-O puts K g1, R f1.
    final fen = withAutoCastling('rk4rb/pppppppp/8/8/8/8/PPPPPPPP/RK4RB', 'w');
    final p = await connect(GameSetup(
        variant: Variant.custom,
        customFen: fen,
        colorChoice: ColorChoice.white));
    expect(play(p.host, 'b1g1'), isTrue);
    await until(() => p.guest.moves.length == 1);
    expect(p.guest.sans.single, 'O-O');
    final b = p.guest.livePosition.board;
    expect(b.pieceAt(dc.Square.g1)?.role, dc.Role.king);
    expect(b.pieceAt(dc.Square.f1)?.role, dc.Role.rook);
    // Shown as the king's destination, like lichess.
    expect(p.guest.displayMoves.single.to, 'g1');
    await p.dispose();
  });
}