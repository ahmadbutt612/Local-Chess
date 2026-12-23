import 'package:chessground/chessground.dart' as cg;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/analysis/analysis_controller.dart';
import 'package:local_chess/src/analysis/analysis_tree.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/pgn.dart';
import 'package:local_chess/src/settings.dart';

void main() {
  setUp(() => AppSettings.instance.engineOn = false);

  AnalysisController open(AnalysisTree tree) =>
      AnalysisController(tree, start: tree.root);
  AnalysisTree game() => importPgn('1. e4 e5 2. Nf3 Nc6 *').single.tree;
  void play(AnalysisController c, String uci) =>
      expect(c.playMove(cg.Move.fromUci(uci)), isTrue);

  test('off the game after a different move, back on it after going back', () {
    final c = open(game());
    expect(c.isOffGame, isFalse);
    play(c, 'e2e4'); // same as the game
    expect(c.isOffGame, isFalse);
    play(c, 'c7c5');
    expect(c.isOffGame, isTrue);
    play(c, 'g1f3'); // also a game move, but in another line
    expect(c.isOffGame, isTrue);
    c.back();
    c.back();
    expect(c.isOffGame, isFalse);
    c.forward();
    expect(c.isOffGame, isFalse);
    c.dispose();
  });

  test('moves after the end of the game are off the game', () {
    final c = open(game());
    c.toEnd();
    expect(c.isOffGame, isFalse);
    play(c, 'f1b5');
    expect(c.isOffGame, isTrue);
    c.dispose();
  });

  test('"Make main line" does not change what was played', () {
    final c = open(game());
    play(c, 'd2d4');
    c.makeMainline(c.current);
    expect(c.isOffGame, isTrue);
    c.toStart();
    play(c, 'e2e4');
    expect(c.isOffGame, isFalse);
    c.dispose();
  });

  test('an empty analysis board never fades', () {
    final c = open(AnalysisTree.fromFen(kStandardFen));
    play(c, 'e2e4');
    expect(c.isOffGame, isFalse);
    c.dispose();
  });
}
