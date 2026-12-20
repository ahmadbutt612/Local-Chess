import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/analysis/analysis_tree.dart';
import 'package:local_chess/src/library/game_record.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/pgn.dart';

GameRecord record({
  String fen = kStandardFen,
  required List<String> moves,
  List<int?>? clocks,
  String result = '*',
  Variant variant = Variant.standard,
}) =>
    GameRecord(
      id: 't',
      date: DateTime(2026, 12, 20),
      white: 'Ahmad',
      black: 'Ali',
      startFen: fen,
      moves: moves,
      clocks: clocks ?? List.filled(moves.length, null),
      myColor: dc.Side.white,
      variant: variant,
      whiteTime: const TimeControl(300000, 3000),
      blackTime: const TimeControl(300000, 3000),
      result: result,
      endReason: result == '*' ? null : EndReason.checkmate,
    );

String importError(String pgn) {
  try {
    importPgn(pgn);
  } on PgnImportException catch (e) {
    return e.message;
  }
  fail('expected the import to fail:\n$pgn');
}

void main() {
  group('export', () {
    test('a played game becomes standard PGN with clocks', () {
      final pgn = recordToPgn(record(
        moves: ['f2f3', 'e7e5', 'g2g4', 'd8h4'],
        clocks: [297000, 299500, 290000, 296000],
        result: '0-1',
      ));
      expect(pgn, contains('[White "Ahmad"]'));
      expect(pgn, contains('[Black "Ali"]'));
      expect(pgn, contains('[Result "0-1"]'));
      expect(pgn, contains('[TimeControl "300+3"]'));
      expect(pgn, contains('[Date "2026.12.20"]'));
      expect(pgn, contains('[%clk 0:04:57]'));
      expect(pgn, contains('2. g4'));
      expect(pgn, contains('Qh4#'));
      expect(pgn.trim(), endsWith('0-1'));
      expect(pgn, isNot(contains('[FEN')));
    });

    test('clock times are written to a tenth of a second', () {
      final pgn = recordToPgn(record(moves: ['e2e4', 'e7e5'], clocks: [294992, 299950]));
      expect(pgn, contains('[%clk 0:04:55]'));
      expect(pgn, contains('[%clk 0:05:00]'));
      final pgn2 = recordToPgn(record(moves: ['e2e4'], clocks: [294870]));
      expect(pgn2, contains('[%clk 0:04:54.9]'));
    });

    test('export -> import keeps moves, clocks and headers', () {
      final r = record(moves: ['e2e4', 'c7c5', 'g1f3', 'd7d6'], clocks: [299000, 298000, 297000, null]);
      final g = importPgn(recordToPgn(r)).single;
      expect(g.tree.mainlineUcis, r.moves);
      expect(g.white, 'Ahmad');
      final path = g.tree.root.mainlineEnd.path;
      expect(path[0].clock, const Duration(seconds: 299));
      expect(path[3].clock, isNull);
    });

    test('variations survive a round trip', () {
      final tree = AnalysisTree.fromFen(kStandardFen, headers: {'White': 'A', 'Black': 'B'});
      final e4 = tree.root.addMove(dc.NormalMove.fromUci('e2e4'));
      final e5 = e4.addMove(dc.NormalMove.fromUci('e7e5'));
      e4.addMove(dc.NormalMove.fromUci('c7c5')).addMove(dc.NormalMove.fromUci('g1f3'));
      e5.addMove(dc.NormalMove.fromUci('g1f3'));
      tree.root.addMove(dc.NormalMove.fromUci('d2d4'));
      final pgn = treeToPgn(tree);
      expect(pgn, contains('( 1. d4 )'));
      expect(pgn, contains('( 1... c5 2. Nf3 )'));
      final back = importPgn(pgn).single.tree;
      expect(back.root.children.map((n) => n.san), ['e4', 'd4']);
      expect(back.root.children.first.children.map((n) => n.san), ['e5', 'c5']);
      expect(back.mainlineUcis, ['e2e4', 'e7e5', 'g1f3']);
    });

    test('Chess960 games carry their start position and castle correctly', () {
      // King b1, rooks a1/g1: both sides castle queen-side (king takes rook).
      final fen = withAutoCastling('rk4rb/pppppppp/8/8/8/8/PPPPPPPP/RK4RB', 'w');
      final r = record(fen: fen, moves: ['b1a1', 'b8a8'], variant: Variant.chess960);
      final pgn = recordToPgn(r);
      expect(pgn, contains('[Variant "Chess960"]'));
      expect(pgn, contains('[SetUp "1"]'));
      expect(pgn, contains('[FEN "rk4rb/pppppppp/8/8/8/8/PPPPPPPP/RK4RB w'));
      expect(pgn, contains('1. O-O-O O-O-O'));
      final back = importPgn(pgn).single.tree;
      expect(back.mainlineUcis, r.moves);
      expect(back.isChess960Like, isTrue);
      final end = back.root.mainlineEnd.position.board;
      expect(end.pieceAt(dc.Square.parse('c1')!)?.role, dc.Role.king);
      expect(end.pieceAt(dc.Square.parse('d8')!)?.role, dc.Role.rook);
    });
  });

  group('import', () {
    test('a typical lichess PGN with comments, NAGs and clocks', () {
      const pgn = r'''
[Event "Rated Blitz game"]
[Site "https://lichess.org/abcdefgh"]
[Date "2026.11.02"]
[White "PlayerOne"]
[Black "PlayerTwo"]
[Result "1-0"]
[TimeControl "180+2"]

1. e4 { [%clk 0:03:00] } 1... e5 { [%clk 0:03:00] } 2. Nf3 $1 { A good move. [%clk 0:02:59] } 2... Nc6?! 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 1-0
''';
      final g = importPgn(pgn).single;
      expect(g.title, 'PlayerOne vs PlayerTwo');
      expect(g.moveCount, 10);
      expect(g.result, '1-0');
      final path = g.tree.root.mainlineEnd.path;
      expect(path[2].nags, [1]);
      expect(path[2].comments, ['A good move.']);
      expect(path[2].clock, const Duration(minutes: 2, seconds: 59));
      expect(path[8].move!.uci, 'e1h1', reason: 'castling as king takes rook');
    });

    test('moves without headers, and several games at once', () {
      expect(importPgn('1. d4 d5 2. c4').single.moveCount, 3);
      final two = importPgn('[White "a"]\n\n1. e4 *\n\n[White "b"]\n\n1. d4 *\n');
      expect(two.map((g) => g.white), ['a', 'b']);
    });

    test('a position without moves (FEN only) is fine', () {
      final g = importPgn('[SetUp "1"]\n[FEN "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"]\n\n*').single;
      expect(g.moveCount, 0);
      expect(g.tree.rootFen, startsWith('4k3/8/8/8/8/8/4P3/4K3 w'));
    });

    test('bad games are skipped when others are fine', () {
      final skipped = <String>[];
      final games = importPgn('[White "ok"]\n\n1. e4 *\n\n[White "bad"]\n\n1. e5 *\n', skipped: skipped);
      expect(games.single.white, 'ok');
      expect(skipped.single, contains('Game 2'));
    });

    test('invalid input is rejected with a clear reason', () {
      expect(importError(''), contains('nothing to import'));
      expect(importError('   \n  '), contains('nothing to import'));
      expect(importError('hello world'), contains('"hello" is not a move'));
      expect(importError('1. e4 e5 2. Nf3 banana Nc6'), contains('"banana"'));
      expect(importError('1. e4 e5 2. Ke3'), contains('Move 2. Ke3'));
      expect(importError('1. e4 e5 2. Nf3 (2. Bc4 Nf6 3. Qxf7)'), contains('in a variation'));
      expect(importError('1. e4 (1. d4 d5'), contains('never closed'));
      expect(importError('1. e4 d5)'), contains('never opened'));
      expect(importError('1. e4 {unfinished comment'), contains('never closed'));
      expect(importError('1. e4 e5 1-0 2. Nf3'), contains('after the game result'));
      expect(importError('[FEN "not a fen"]\n\n1. e4'), contains('FEN'));
      expect(importError('[SetUp "1"]\n[FEN "8/8/8/8/8/8/8/8 w - - 0 1"]\n\n*'), contains('not a legal position'));
      expect(importError('[Variant "Atomic"]\n\n1. e4 e5'), contains('Only standard chess and Chess960'));
      expect(importError('[Event "x"\n\n1. e4'), contains('header line'));
      expect(importError('[Event "x"]\n\n*'), contains('No moves'));
      expect(importError('1. e4 -- 2. d4'), contains('Null moves'));
    });
  });

  test('file names for exports', () {
    expect(pgnFileName({'White': 'Ahmad Butt', 'Black': 'Ali', 'Date': '2026.12.20'}),
        'Ahmad_Butt_vs_Ali_2026-12-20.pgn');
    expect(pgnFileName({}), 'game.pgn');
  });
}
