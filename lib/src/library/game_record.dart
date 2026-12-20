import 'package:dartchess/dartchess.dart' as dc;

import '../models.dart';

/// A game saved on this device: one you played, or one you imported.
class GameRecord {
  GameRecord({
    required this.id,
    required this.date,
    required this.white,
    required this.black,
    required this.startFen,
    required this.moves,
    required this.clocks,
    this.myColor,
    this.variant = Variant.standard,
    this.label = 'Standard',
    this.oddsText,
    this.whiteTime,
    this.blackTime,
    this.result = '*',
    this.endReason,
    this.resultText,
    this.imported = false,
    this.pgn,
  });

  /// Also the file name: sortable date + random suffix.
  final String id;
  final DateTime date;
  String white;
  String black;
  final String startFen;

  /// Main line in UCI (castling as king takes rook).
  final List<String> moves;

  /// Mover's remaining time (ms) after each move; null where unknown.
  final List<int?> clocks;

  /// The colour this device played, null for imported games.
  final dc.Side? myColor;
  final Variant variant;
  final String label;
  final String? oddsText;
  final TimeControl? whiteTime;
  final TimeControl? blackTime;

  /// PGN result: '1-0', '0-1', '1/2-1/2' or '*' (unfinished).
  String result;
  EndReason? endReason;

  /// Human-readable ending ("White resigned"), or null.
  String? resultText;

  final bool imported;

  /// Imported games keep their original PGN (variations, comments...).
  String? pgn;

  bool get finished => result != '*';
  bool get isChess960Like =>
      variant != Variant.standard || startFen.split(' ').first != kStandardFen.split(' ').first;

  /// From this device's point of view: 'win', 'loss', 'draw' or null.
  String? get outcomeForMe {
    if (myColor == null || !finished) return null;
    if (result == '1/2-1/2') return 'draw';
    final whiteWon = result == '1-0';
    return (whiteWon == (myColor == dc.Side.white)) ? 'win' : 'loss';
  }

  String? get opponentName => myColor == null
      ? null
      : (myColor == dc.Side.white ? black : white);

  String get timeLabel {
    final w = whiteTime, b = blackTime;
    if (w == null || b == null) return '';
    return w == b ? '${w.label} ${w.category}' : '${w.label} vs ${b.label}';
  }

  static String pgnResultOf(GameResult r) => switch (r.reason) {
        EndReason.aborted => '*',
        _ when r.winner == null => '1/2-1/2',
        _ => r.winner == dc.Side.white ? '1-0' : '0-1',
      };

  Map<String, dynamic> toJson() => {
        'format': 1,
        'id': id,
        'date': date.toIso8601String(),
        'white': white,
        'black': black,
        'fen': startFen,
        'moves': moves,
        'clocks': clocks,
        'me': myColor == null ? null : sideCode(myColor!),
        'variant': variant.name,
        'label': label,
        'odds': oddsText,
        'wt': whiteTime?.toJson(),
        'bt': blackTime?.toJson(),
        'result': result,
        'reason': endReason?.name,
        'resultText': resultText,
        'imported': imported,
        'pgn': pgn,
      };

  static GameRecord fromJson(Map<String, dynamic> j) => GameRecord(
        id: j['id'] as String,
        date: DateTime.tryParse(j['date'] as String? ?? '') ?? DateTime(2000),
        white: j['white'] as String? ?? 'White',
        black: j['black'] as String? ?? 'Black',
        startFen: j['fen'] as String? ?? kStandardFen,
        moves: ((j['moves'] as List?) ?? const []).cast<String>().toList(),
        clocks: ((j['clocks'] as List?) ?? const [])
            .map((e) => (e as num?)?.toInt())
            .toList(),
        myColor: j['me'] == null ? null : sideFromCode(j['me'] as String),
        variant: Variant.values.asNameMap()[j['variant']] ?? Variant.standard,
        label: j['label'] as String? ?? 'Standard',
        oddsText: j['odds'] as String?,
        whiteTime: j['wt'] is Map<String, dynamic>
            ? TimeControl.fromJson(j['wt'] as Map<String, dynamic>)
            : null,
        blackTime: j['bt'] is Map<String, dynamic>
            ? TimeControl.fromJson(j['bt'] as Map<String, dynamic>)
            : null,
        result: j['result'] as String? ?? '*',
        endReason: EndReason.values.asNameMap()[j['reason']],
        resultText: j['resultText'] as String?,
        imported: j['imported'] == true,
        pgn: j['pgn'] as String?,
      );
}
