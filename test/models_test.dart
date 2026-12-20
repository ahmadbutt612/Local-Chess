import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/models.dart';

void main() {
  test('Chess960 numbering: 518 is the classical setup', () {
    expect(chess960BackRank(518), 'RNBQKBNR');
    expect(chess960BackRank(0), 'BBQNNRKR');
  });

  test('all 960 Freestyle positions are distinct and legal', () {
    final seen = <String>{};
    for (var i = 0; i < 960; i++) {
      final rank = chess960BackRank(i);
      expect(seen.add(rank), isTrue, reason: 'duplicate at $i');
      final fen = chess960Fen(i);
      expect(validateFen(fen), isNull, reason: fen);
      final pos = dc.Chess.fromSetup(dc.Setup.parseFen(fen));
      // King between rooks, bishops on opposite colours.
      final k = rank.indexOf('K');
      expect(rank.indexOf('R') < k && rank.lastIndexOf('R') > k, isTrue);
      final b1 = rank.indexOf('B'), b2 = rank.lastIndexOf('B');
      expect((b1 + b2).isOdd, isTrue);
      expect(pos.legalMoves.isNotEmpty, isTrue);
    }
    expect(seen.length, 960);
  });

  test('odds presets remove the right piece and keep positions legal', () {
    for (final odds in OddsPreset.values) {
      for (final side in dc.Side.values) {
        final fen = applyOdds(kStandardFen, odds, side);
        expect(validateFen(fen), isNull, reason: '$odds $side: $fen');
      }
    }
    final knight = applyOdds(kStandardFen, OddsPreset.knight, dc.Side.white);
    expect(knight.split(' ')[0], 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/R1BQKBNR');
    final rook = applyOdds(kStandardFen, OddsPreset.rook, dc.Side.black);
    expect(rook.split(' ')[0], '1nbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR');
    // Black lost the a8 rook, so only king-side castling remains for black.
    expect(rook.split(' ')[2], 'HAh');
    final pawn = applyOdds(kStandardFen, OddsPreset.pawn, dc.Side.white);
    expect(pawn.split(' ')[0], 'rnbqkbnr/pppppppp/8/8/8/8/PPPPP1PP/RNBQKBNR');
  });

  test('castling works in standard notation from auto-castling FEN', () {
    final fen = withAutoCastling(
        'r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R', 'w');
    final pos = dc.Chess.fromSetup(dc.Setup.parseFen(fen));
    final moves = dc.makeLegalMoves(pos);
    expect(moves[dc.Square.e1]!.contains(dc.Square.g1), isTrue);
    expect(moves[dc.Square.e1]!.contains(dc.Square.c1), isTrue);
  });

  test('game setup resolves colours, time odds and swaps on rematch', () {
    final setup = GameSetup(
      colorChoice: ColorChoice.white,
      hostTime: const TimeControl(300000, 0),
      guestTime: const TimeControl(60000, 2000),
      odds: OddsPreset.queen,
      oddsGiver: OddsGiver.host,
    );
    final g1 = setup.makeGame();
    expect(g1.hostColor, dc.Side.white);
    expect(g1.whiteTime, const TimeControl(300000, 0));
    expect(g1.blackTime, const TimeControl(60000, 2000));
    expect(g1.startFen.split(' ')[0].contains('Q'), isFalse);
    final g2 = setup.makeGame(previous: g1);
    expect(g2.hostColor, dc.Side.black);
    expect(g2.blackTime, const TimeControl(300000, 0));
    expect(g2.startFen.split(' ')[0].contains('q'), isFalse);
    expect(g2.startFen.split(' ')[0].contains('Q'), isTrue);
    expect(g2.number, 2);
    final round = GameInfo.fromJson(g2.toJson());
    expect(round.startFen, g2.startFen);
    expect(round.hostColor, g2.hostColor);
  });
}
