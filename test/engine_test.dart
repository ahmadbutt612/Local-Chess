import 'dart:io';

import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/engine/stockfish.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/platform.dart';

import 'helpers.dart';

AnalysisRequest req(String fen,
        {List<String> moves = const [], int multiPv = 1, int? depth}) {
  var pos = dc.Chess.fromSetup(dc.Setup.parseFen(fen));
  for (final m in moves) {
    pos = pos.play(dc.Move.parse(m)!) as dc.Chess;
  }
  return AnalysisRequest(
      rootFen: fen, moves: moves, fen: pos.fen, turn: pos.turn, multiPv: multiPv, depth: depth);
}

/// Runs the real Stockfish 19 bundled for Windows (windows/engine/), if it
/// has been downloaded (tool/fetch_stockfish.ps1).
void main() async {
  final path = Platform.isWindows ? await NativeBridge.instance.stockfishPath() : null;
  final skip = path == null ? 'Stockfish not downloaded' : null;

  late StockfishEngine engine;
  setUp(() async {
    engine = StockfishEngine(threads: 2, hashMb: 32);
    expect(await engine.start(), isTrue, reason: engine.error.value);
  });
  tearDown(() => engine.dispose());

  test('finds mate in one, from White\'s point of view', () async {
    const fen = 'r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4';
    engine.analyze(req(fen, multiPv: 2, depth: 10));
    await until(() => engine.eval.value?.finished == true);
    final best = engine.eval.value!.best!;
    expect(best.mate, 1);
    expect(best.label, 'M1');
    expect(best.moves.first, 'h5f7');
    expect(engine.name, contains('Stockfish'));
  }, skip: skip);

  test('scores are from White\'s view when Black is to move', () async {
    // Black is a queen up and to move.
    const fen = 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 0 3';
    engine.analyze(req(fen, depth: 10));
    await until(() => engine.eval.value?.finished == true);
    final cp = engine.eval.value!.best!.cp!;
    expect(cp, lessThan(-500));
    expect(engine.eval.value!.best!.whiteChances, lessThan(-0.5));
  }, skip: skip);

  test('switching positions mid-search only reports the new one', () async {
    engine.analyze(req(kStandardFen, multiPv: 3));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final second = req(kStandardFen, moves: ['e2e4', 'e7e5'], multiPv: 3, depth: 12);
    engine.analyze(second);
    await until(() => engine.eval.value?.finished == true);
    final e = engine.eval.value!;
    expect(e.fen, second.fen);
    expect(e.lines, hasLength(3));
    expect(e.lines.map((l) => l.multipv), [1, 2, 3]);
    // Every line starts with a legal White move in the new position.
    final pos = dc.Chess.fromSetup(dc.Setup.parseFen(second.fen));
    for (final l in e.lines) {
      expect(pos.isLegal(dc.Move.parse(l.moves.first)!), isTrue, reason: l.moves.first);
    }
  }, skip: skip);

  test('Chess960: castling is sent as king takes rook', () async {
    // King b1, rooks a1/g1: White castles queen-side at once (b1 takes a1).
    final fen = withAutoCastling('rk4rb/pppppppp/8/8/8/8/PPPPPPPP/RK4RB', 'w');
    final start = dc.Chess.fromSetup(dc.Setup.parseFen(fen));
    expect(start.isLegal(dc.NormalMove.fromUci('b1a1')), isTrue);
    final r = req(fen, moves: ['b1a1'], multiPv: 3, depth: 8);
    engine.analyze(r);
    await until(() => engine.eval.value?.finished == true);
    final pos = dc.Chess.fromSetup(dc.Setup.parseFen(r.fen));
    expect(pos.board.pieceAt(dc.Square.parse('c1')!)?.role, dc.Role.king);
    for (final l in engine.eval.value!.lines) {
      expect(pos.isLegal(dc.Move.parse(l.moves.first)!), isTrue, reason: l.moves.first);
    }
  }, skip: skip);
}
