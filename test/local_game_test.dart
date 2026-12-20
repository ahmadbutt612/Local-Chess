import 'dart:io';

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/chess_clock.dart';
import 'package:local_chess/src/game_controller.dart';
import 'package:local_chess/src/library/game_store.dart';
import 'package:local_chess/src/models.dart';

GameController localGame({TimeControl tc = const TimeControl(60000, 2000)}) =>
    GameController.local(
      setup: GameSetup(colorChoice: ColorChoice.white, hostTime: tc, guestTime: tc),
      whiteName: 'Ann',
      blackName: 'Ben',
    );

bool move(GameController c, String uci) =>
    c.playUserMove(cg.Move.fromUci(uci));

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('lc_local_');
    GameStore.instance.useDirectory(dir);
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('pass and play', () {
    test('both sides move on one device; names and colours', () {
      final c = localGame();
      expect(c.hasGame, isTrue);
      expect(c.info!.hostColor, dc.Side.white);
      expect(c.inPremoveMode, isFalse);
      expect(move(c, 'e2e4'), isTrue);
      expect(c.isMyTurn, isTrue);
      expect(move(c, 'e7e5'), isTrue);
      expect(c.clockRunning, dc.Side.white);
      expect(move(c, 'e1e3'), isFalse); // still illegal moves rejected
      c.dispose();
    });

    test('resign: the side to move resigns', () {
      final c = localGame();
      move(c, 'e2e4');
      move(c, 'e7e5');
      move(c, 'g1f3');
      expect(c.resigningSide, dc.Side.black);
      c.resign();
      expect(c.result!.winner, dc.Side.white);
      expect(c.result!.reason, EndReason.resign);
      c.dispose();
    });

    test('draw needs no reply, rematch swaps colours at once', () {
      final c = localGame();
      move(c, 'e2e4');
      move(c, 'e7e5');
      c.offerDraw();
      expect(c.result!.reason, EndReason.agreement);
      c.offerRematch();
      expect(c.isOver, isFalse);
      expect(c.info!.number, 2);
      expect(c.info!.hostColor, dc.Side.black); // Ann now plays Black
      c.dispose();
    });

    test('take back restores the position and the mover\'s clock', () async {
      final c = localGame();
      move(c, 'e2e4');
      move(c, 'e7e5');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      move(c, 'g1f3'); // White used ~250 ms, got +2 s
      final whiteAfter = c.moveClocks.last!;
      expect(whiteAfter, greaterThan(60000));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      move(c, 'b8c6');
      expect(c.moves.length, 4);

      c.takeBack(); // undo ...Nc6: Black back to 60 s, Black to move
      expect(c.moves.length, 3);
      expect(c.livePosition.turn, dc.Side.black);
      expect(c.remainingMs(dc.Side.black), closeTo(60000, 50));
      expect(c.remainingMs(dc.Side.white), whiteAfter);
      expect(c.clockRunning, dc.Side.black);
      expect(c.moveClocks.length, 3);

      c.takeBack();
      c.takeBack();
      expect(c.moves.length, 1);
      expect(c.clockRunning, isNull); // clocks start after move 2
      c.takeBack();
      expect(c.moves, isEmpty);
      expect(c.canTakeBack, isFalse);
      c.dispose();
    });

    test('games are saved without a "me", so both names show', () async {
      final c = localGame();
      move(c, 'f2f3');
      move(c, 'e7e5');
      move(c, 'g2g4');
      move(c, 'd8h4');
      expect(c.isOver, isTrue);
      final r = c.record!;
      expect(r.myColor, isNull);
      expect(r.white, 'Ann');
      expect(r.black, 'Ben');
      expect(r.result, '0-1');
      expect(r.clocks.length, 4);
      c.dispose();
    });
  });

  test('clockAt shows the time each player had at an earlier move', () async {
    final c = localGame(tc: const TimeControl(60000, 0));
    move(c, 'e2e4');
    move(c, 'e7e5');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    move(c, 'g1f3');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    move(c, 'b8c6');
    final w = c.moveClocks[2]!;
    final b = c.moveClocks[3]!;
    expect(w, lessThan(59800));
    expect(b, lessThan(59800));
    // Before any move: the starting time.
    expect(c.clockAt(dc.Side.white, 0), 60000);
    // After 1. e4 e5 2. Nf3: White has w, Black still 60 s.
    expect(c.clockAt(dc.Side.white, 3), w);
    expect(c.clockAt(dc.Side.black, 3), 60000);
    expect(c.clockAt(dc.Side.black, 4), b);
    c.viewPly(3);
    expect(c.displayMs(dc.Side.white), w);
    expect(c.displayMs(dc.Side.black), 60000);
    c.viewPly(null);
    c.dispose();
  });

  group('chess clock', () {
    late int now;
    ChessClock make(ChessClockConfig cfg) => ChessClock(cfg, now: () => now);
    setUp(() => now = 0);

    test('first tap starts the opponent (White); increment is added', () {
      final k = make(ChessClockConfig(
          top: const TimeControl(60000, 2000),
          bottom: const TimeControl(60000, 2000)));
      expect(k.press(1), isTrue); // bottom = Black starts White's clock
      expect(k.white, 0);
      expect(k.running, 0);
      now += 5000;
      expect(k.remaining(0), 55000);
      expect(k.press(1), isFalse); // not your turn
      k.press(0);
      expect(k.remaining(0), 57000);
      expect(k.moves[0], 1);
      expect(k.running, 1);
    });

    test('pause stops time', () {
      final k = make(ChessClockConfig(
          top: const TimeControl(60000, 0), bottom: const TimeControl(60000, 0)));
      k.press(1);
      now += 1000;
      k.pause();
      now += 10000;
      expect(k.remaining(0), 59000);
      expect(k.press(0), isFalse);
      k.resume();
      now += 1000;
      expect(k.remaining(0), 58000);
    });

    test('simple delay and Bronstein', () {
      final d = make(ChessClockConfig(
          top: const TimeControl(60000, 3000),
          bottom: const TimeControl(60000, 3000),
          mode: ClockMode.delay));
      d.press(1);
      now += 2000;
      expect(d.remaining(0), 60000);
      expect(d.delayLeft(0), 1000);
      now += 3000;
      expect(d.remaining(0), 58000);
      d.press(0);
      expect(d.remaining(0), 58000);

      now = 0;
      final b = make(ChessClockConfig(
          top: const TimeControl(60000, 3000),
          bottom: const TimeControl(60000, 3000),
          mode: ClockMode.bronstein));
      b.press(1);
      now += 2000;
      b.press(0); // used 2 s, gets 2 s back
      expect(b.remaining(0), 60000);
      now += 5000;
      b.press(1); // used 5 s, gets 3 s back
      expect(b.remaining(1), 58000);
    });

    test('flag, time odds and stage bonus', () {
      final k = make(ChessClockConfig(
          top: const TimeControl(10000, 0),
          bottom: const TimeControl(60000, 0),
          stageMoves: 1,
          stageBonusMs: 60000));
      k.press(0); // top taps: bottom plays White
      expect(k.white, 1);
      now += 1000;
      k.press(1); // bottom's first move: +60 s bonus
      expect(k.remaining(1), 119000);
      now += 10001;
      expect(k.tick(), ClockEvent.flag);
      expect(k.flagged, 0);
      expect(k.remaining(0), 0);
      expect(k.press(1), isFalse);
      k.reset();
      expect(k.started, isFalse);
      expect(k.remaining(0), 10000);
    });

    test('low-time warning once per player', () {
      final k = make(ChessClockConfig(
          top: const TimeControl(60000, 0), bottom: const TimeControl(60000, 0)));
      k.press(1);
      now += 51000;
      expect(k.tick(), ClockEvent.lowTime);
      expect(k.tick(), ClockEvent.none);
    });

    test('config survives JSON', () {
      final c = ChessClockConfig(
          top: const TimeControl(90000, 0),
          bottom: const TimeControl(300000, 5000),
          mode: ClockMode.bronstein,
          stageMoves: 40,
          stageBonusMs: 1800000);
      final back = ChessClockConfig.fromJson(c.toJson());
      expect(back.toJson(), c.toJson());
      expect(ChessClockConfig.fromJson({'junk': 1}).mode, ClockMode.increment);
    });
  });
}
