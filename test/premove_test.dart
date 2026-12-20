import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/premove.dart';
import 'package:local_chess/src/settings.dart';

import 'helpers.dart';

dc.Square sq(String s) => dc.Square.parse(s)!;
Set<String> names(Iterable<dc.Square> s) => {for (final x in s) x.name};

void main() {
  setUp(() => AppSettings.instance.premoveMode = PremoveMode.multiple);

  group('premove geometry', () {
    final start = dc.Chess.initial;

    test('pieces can target squares regardless of whose turn it is', () {
      Set<String> t(String from) => names(premoveTargets(start.board, sq(from),
          castles: start.castles, chess960: false));
      expect(t('e2'), {'e3', 'e4', 'd3', 'f3'});
      expect(t('b1'), {'a3', 'c3', 'd2'});
      // Own pieces block a rook, but their square is allowed (recaptures).
      expect(t('a1'), {'a2', 'b1'});
      // Enemy pieces don't block (they may move away).
      expect(t('d8'), containsAll(['d7', 'c8', 'e8', 'c7', 'e7']));
    });

    test('castling targets: the rook square, and g1/c1 in standard chess', () {
      final pos = dc.Chess.fromSetup(dc.Setup.parseFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1'));
      final std = names(premoveTargets(pos.board, sq('e1'), castles: pos.castles, chess960: false));
      expect(std, containsAll(['h1', 'g1', 'a1', 'c1', 'd1', 'f1', 'e2']));
      final c960 = names(premoveTargets(pos.board, sq('e1'), castles: pos.castles, chess960: true));
      expect(c960, containsAll(['h1', 'a1']));
      expect(c960, isNot(contains('g1')));
    });

    test('applying a castling premove moves king and rook', () {
      final pos = dc.Chess.fromSetup(dc.Setup.parseFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1'));
      for (final to in ['g1', 'h1']) {
        final b = applyPremove(pos.board, dc.NormalMove(from: sq('e1'), to: sq(to)), pos.castles);
        expect(b.pieceAt(sq('g1'))?.role, dc.Role.king, reason: to);
        expect(b.pieceAt(sq('f1'))?.role, dc.Role.rook, reason: to);
        expect(b.pieceAt(sq('h1')), isNull, reason: to);
      }
    });

    test('resolving: promotions default to a queen, illegal moves are rejected', () {
      final pos = dc.Chess.fromSetup(dc.Setup.parseFen('8/4P3/8/8/8/8/k7/4K3 w - - 0 1'));
      final m = resolvePremove(pos, dc.NormalMove(from: sq('e7'), to: sq('e8')));
      expect(m?.promotion, dc.Role.queen);
      expect(resolvePremove(pos, dc.NormalMove(from: sq('e7'), to: sq('d8'))), isNull);
      expect(resolvePremove(pos, dc.NormalMove(from: sq('a2'), to: sq('a3'))), isNull,
          reason: 'not my piece');
    });
  });

  test('several premoves are played one per turn, over the network', () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    final w = p.white, b = p.black;
    expect(b.inPremoveMode, isTrue);
    expect(w.inPremoveMode, isFalse, reason: 'white is to move');
    expect(b.queuePremove(cg.Move.fromUci('e7e5')), isTrue);
    expect(b.queuePremove(cg.Move.fromUci('g8f6')), isTrue);
    expect(b.queuePremove(cg.Move.fromUci('a1a8')), isFalse, reason: 'not black\'s piece');
    expect(b.premoves, hasLength(2));
    expect(b.premoveBoard.pieceAt(sq('e5'))?.role, dc.Role.pawn);
    expect(b.premoveSquares, containsAll(['e7', 'e5', 'g8', 'f6']));
    // Further premoves are offered on the premove board: e7 is free now.
    expect(b.validMoves['f8']?.contains('c5'), isTrue);

    expect(play(w, 'e2e4'), isTrue);
    await until(() => w.moves.length == 2);
    expect(w.sans, ['e4', 'e5']);
    expect(b.premoves, hasLength(1));

    expect(play(w, 'g1f3'), isTrue);
    await until(() => w.moves.length == 4);
    expect(w.sans.last, 'Nf6');
    expect(b.premoves, isEmpty);
    await p.dispose();
  });

  test('an illegal premove cancels the whole queue', () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    final w = p.white, b = p.black;
    expect(b.queuePremove(cg.Move.fromUci('e7e5')), isTrue);
    expect(b.queuePremove(cg.Move.fromUci('e5e4')), isTrue);
    expect(b.queuePremove(cg.Move.fromUci('d8h4')), isTrue);
    play(w, 'e2e4');
    await until(() => w.moves.length == 2);
    play(w, 'g1f3');
    await until(() => b.moves.length == 3);
    // e5-e4 is blocked by White's pawn now: nothing is played, queue cleared.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(b.premoves, isEmpty);
    expect(b.isMyTurn, isTrue);
    expect(w.moves, hasLength(3));
    await p.dispose();
  });

  test('"one move" mode keeps only the latest premove', () async {
    AppSettings.instance.premoveMode = PremoveMode.single;
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    final b = p.black;
    expect(b.queuePremove(cg.Move.fromUci('e7e5')), isTrue);
    expect(b.queuePremove(cg.Move.fromUci('d7d5')), isTrue);
    expect(b.premoves.single.uci, 'd7d5');
    b.cancelPremoves();
    expect(b.premoves, isEmpty);
    await p.dispose();
  });

  test('premoves off: nothing can be queued', () async {
    AppSettings.instance.premoveMode = PremoveMode.off;
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    expect(p.black.inPremoveMode, isFalse);
    expect(p.black.queuePremove(cg.Move.fromUci('e7e5')), isFalse);
    await p.dispose();
  });
}
