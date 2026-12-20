import 'dart:math';

import 'package:dartchess/dartchess.dart' as dc;

const String kStandardFen =
    'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

/// Short colour code used on the wire: 'w' or 'b'.
String sideCode(dc.Side s) => s == dc.Side.white ? 'w' : 'b';
dc.Side sideFromCode(String c) => c == 'b' ? dc.Side.black : dc.Side.white;
String sideName(dc.Side s) => s == dc.Side.white ? 'White' : 'Black';

// ---------------------------------------------------------------------------
// Time control
// ---------------------------------------------------------------------------

class TimeControl {
  const TimeControl(this.baseMs, this.incMs) : unlimited = false;
  const TimeControl.unlimited()
      : baseMs = 0,
        incMs = 0,
        unlimited = true;

  final int baseMs;
  final int incMs;
  final bool unlimited;

  static TimeControl minutes(double minutes, int incSeconds) =>
      TimeControl((minutes * 60000).round(), incSeconds * 1000);

  Map<String, dynamic> toJson() =>
      {'base': baseMs, 'inc': incMs, 'unl': unlimited};

  static TimeControl fromJson(Map<String, dynamic> j) => j['unl'] == true
      ? const TimeControl.unlimited()
      : TimeControl((j['base'] as num).toInt(), (j['inc'] as num).toInt());

  /// "5+3", "Â½+0", "âˆž" ...
  String get label {
    if (unlimited) return 'âˆž';
    return '${formatMinutes(baseMs)}+${incMs ~/ 1000}';
  }

  /// Bullet / Blitz / Rapid / Classical, using lichess' estimate
  /// (base + 40 * increment).
  String get category {
    if (unlimited) return 'Unlimited';
    final est = baseMs / 1000 + 40 * incMs / 1000;
    if (est < 29) return 'UltraBullet';
    if (est < 180) return 'Bullet';
    if (est < 480) return 'Blitz';
    if (est < 1500) return 'Rapid';
    return 'Classical';
  }

  @override
  bool operator ==(Object other) =>
      other is TimeControl &&
      other.baseMs == baseMs &&
      other.incMs == incMs &&
      other.unlimited == unlimited;

  @override
  int get hashCode => Object.hash(baseMs, incMs, unlimited);
}

String formatMinutes(int ms) {
  final secs = ms ~/ 1000;
  if (secs % 60 == 0) return '${secs ~/ 60}';
  switch (secs) {
    case 15:
      return 'Â¼';
    case 30:
      return 'Â½';
    case 45:
      return 'Â¾';
    case 90:
      return '1Â½';
  }
  return (secs / 60).toStringAsFixed(1);
}

// ---------------------------------------------------------------------------
// Game setup chosen by the host
// ---------------------------------------------------------------------------

enum Variant { standard, chess960, custom }

enum ColorChoice { white, random, black }

enum OddsGiver { host, guest }

enum OddsPreset {
  none('No odds'),
  pawn('Pawn (f-pawn)'),
  knight('Knight'),
  bishop('Bishop'),
  rook('Rook'),
  queen('Queen'),
  twoKnights('Two knights'),
  rookKnight('Rook and knight'),
  queenRook('Queen and rook');

  const OddsPreset(this.label);
  final String label;
}

class GameSetup {
  GameSetup({
    this.variant = Variant.standard,
    this.random960 = true,
    this.chess960Id = 518,
    this.customFen = kStandardFen,
    this.odds = OddsPreset.none,
    this.oddsGiver = OddsGiver.host,
    this.colorChoice = ColorChoice.random,
    this.hostTime = const TimeControl(5 * 60000, 3000),
    this.guestTime = const TimeControl(5 * 60000, 3000),
  });

  Variant variant;
  bool random960;
  int chess960Id;
  String customFen;
  OddsPreset odds;
  OddsGiver oddsGiver;
  ColorChoice colorChoice;
  TimeControl hostTime;
  TimeControl guestTime;

  bool get hasTimeOdds => hostTime != guestTime;

  String get variantLabel => switch (variant) {
        Variant.standard => 'Standard',
        Variant.chess960 => 'Freestyle (Chess960)',
        Variant.custom => 'Custom position',
      };

  /// One line, shown in the join list.
  String describe() {
    final parts = <String>[];
    parts.add(hasTimeOdds
        ? '${hostTime.label} vs ${guestTime.label}'
        : '${hostTime.label} ${hostTime.category}');
    parts.add(variantLabel);
    if (odds != OddsPreset.none && variant != Variant.custom) {
      parts.add(
          '${oddsGiver == OddsGiver.host ? 'Host' : 'Guest'} gives ${odds.label.toLowerCase()} odds');
    }
    return parts.join(' â€¢ ');
  }

  /// Resolves a concrete game from the setup.
  /// [previous] is the last game (for rematches: colours swap).
  GameInfo makeGame({GameInfo? previous, Random? rng}) {
    rng ??= Random();
    final dc.Side hostColor;
    if (previous != null) {
      hostColor = previous.hostColor.opposite;
    } else {
      hostColor = switch (colorChoice) {
        ColorChoice.white => dc.Side.white,
        ColorChoice.black => dc.Side.black,
        ColorChoice.random => rng.nextBool() ? dc.Side.white : dc.Side.black,
      };
    }
    String fen;
    String label;
    int? id960;
    switch (variant) {
      case Variant.standard:
        fen = kStandardFen;
        label = 'Standard';
      case Variant.chess960:
        id960 = random960 ? rng.nextInt(960) : chess960Id.clamp(0, 959);
        fen = chess960Fen(id960);
        label = 'Freestyle #$id960';
      case Variant.custom:
        fen = customFen;
        label = 'Custom position';
    }
    String? oddsText;
    if (variant != Variant.custom && odds != OddsPreset.none) {
      final giverColor =
          oddsGiver == OddsGiver.host ? hostColor : hostColor.opposite;
      fen = applyOdds(fen, odds, giverColor);
      oddsText = '${sideName(giverColor)} gives ${odds.label.toLowerCase()} odds';
    }
    return GameInfo(
      number: (previous?.number ?? 0) + 1,
      startFen: fen,
      hostColor: hostColor,
      whiteTime: hostColor == dc.Side.white ? hostTime : guestTime,
      blackTime: hostColor == dc.Side.black ? hostTime : guestTime,
      label: label,
      oddsText: oddsText,
      chess960Id: id960,
      variant: variant,
    );
  }

  Map<String, dynamic> toJson() => {
        'variant': variant.name,
        'r960': random960,
        'id960': chess960Id,
        'fen': customFen,
        'odds': odds.name,
        'giver': oddsGiver.name,
        'color': colorChoice.name,
        'ht': hostTime.toJson(),
        'gt': guestTime.toJson(),
      };

  static GameSetup fromJson(Map<String, dynamic> j) => GameSetup(
        variant: Variant.values.byName(j['variant'] as String),
        random960: j['r960'] as bool,
        chess960Id: (j['id960'] as num).toInt(),
        customFen: j['fen'] as String,
        odds: OddsPreset.values.byName(j['odds'] as String),
        oddsGiver: OddsGiver.values.byName(j['giver'] as String),
        colorChoice: ColorChoice.values.byName(j['color'] as String),
        hostTime: TimeControl.fromJson(j['ht'] as Map<String, dynamic>),
        guestTime: TimeControl.fromJson(j['gt'] as Map<String, dynamic>),
      );
}

/// A concrete game: start position, colours and clocks.
class GameInfo {
  GameInfo({
    required this.number,
    required this.startFen,
    required this.hostColor,
    required this.whiteTime,
    required this.blackTime,
    required this.label,
    required this.variant,
    this.oddsText,
    this.chess960Id,
  });

  final int number;
  final String startFen;
  final dc.Side hostColor;
  final TimeControl whiteTime;
  final TimeControl blackTime;
  final String label;
  final Variant variant;
  final String? oddsText;
  final int? chess960Id;

  bool get isChess960Like => variant != Variant.standard;
  bool get unlimited => whiteTime.unlimited && blackTime.unlimited;

  TimeControl timeOf(dc.Side s) => s == dc.Side.white ? whiteTime : blackTime;

  String get timeLabel => whiteTime == blackTime
      ? '${whiteTime.label} â€¢ ${whiteTime.category}'
      : 'White ${whiteTime.label} â€¢ Black ${blackTime.label}';

  Map<String, dynamic> toJson() => {
        'no': number,
        'fen': startFen,
        'host': sideCode(hostColor),
        'wt': whiteTime.toJson(),
        'bt': blackTime.toJson(),
        'label': label,
        'variant': variant.name,
        'odds': oddsText,
        'id960': chess960Id,
      };

  static GameInfo fromJson(Map<String, dynamic> j) => GameInfo(
        number: (j['no'] as num).toInt(),
        startFen: j['fen'] as String,
        hostColor: sideFromCode(j['host'] as String),
        whiteTime: TimeControl.fromJson(j['wt'] as Map<String, dynamic>),
        blackTime: TimeControl.fromJson(j['bt'] as Map<String, dynamic>),
        label: j['label'] as String,
        variant: Variant.values.byName(j['variant'] as String),
        oddsText: j['odds'] as String?,
        chess960Id: (j['id960'] as num?)?.toInt(),
      );
}

// ---------------------------------------------------------------------------
// Results
// ---------------------------------------------------------------------------

enum EndReason {
  checkmate,
  stalemate,
  insufficientMaterial,
  threefold,
  fiftyMoves,
  resign,
  timeout,
  timeoutVsInsufficient,
  agreement,
  aborted,
  opponentLeft,
}

class GameResult {
  const GameResult(this.winner, this.reason);
  final dc.Side? winner;
  final EndReason reason;

  String get score => reason == EndReason.aborted
      ? 'â€”'
      : winner == null
          ? 'Â½-Â½'
          : winner == dc.Side.white
              ? '1-0'
              : '0-1';

  String get headline => switch (reason) {
        EndReason.aborted => 'Game aborted',
        _ when winner == null => 'Draw',
        _ => '${sideName(winner!)} is victorious',
      };

  String get detail => switch (reason) {
        EndReason.checkmate => 'Checkmate',
        EndReason.stalemate => 'Stalemate',
        EndReason.insufficientMaterial => 'Insufficient material',
        EndReason.threefold => 'Threefold repetition',
        EndReason.fiftyMoves => 'Fifty-move rule',
        EndReason.resign => '${sideName(winner!.opposite)} resigned',
        EndReason.timeout => '${sideName(winner!.opposite)} ran out of time',
        EndReason.timeoutVsInsufficient =>
          'Time out vs insufficient material',
        EndReason.agreement => 'Draw by agreement',
        EndReason.aborted => 'Game aborted',
        EndReason.opponentLeft => '${sideName(winner!.opposite)} left the game',
      };

  Map<String, dynamic> toJson() => {
        'w': winner == null ? null : sideCode(winner!),
        'r': reason.name,
      };

  static GameResult fromJson(Map<String, dynamic> j) => GameResult(
        j['w'] == null ? null : sideFromCode(j['w'] as String),
        EndReason.values.byName(j['r'] as String),
      );
}

// ---------------------------------------------------------------------------
// Chess960 / Freestyle
// ---------------------------------------------------------------------------

/// Back rank (white, a..h) for Chess960 position [id] (0..959), using the
/// standard Scharnagl numbering (518 is the classical setup).
String chess960BackRank(int id) {
  final rank = List<String?>.filled(8, null);
  var n = id;
  rank[(n % 4) * 2 + 1] = 'B'; // light-squared bishop: b, d, f, h
  n ~/= 4;
  rank[(n % 4) * 2] = 'B'; // dark-squared bishop: a, c, e, g
  n ~/= 4;
  final q = n % 6;
  n ~/= 6;
  List<int> empty() => [for (var i = 0; i < 8; i++) if (rank[i] == null) i];
  rank[empty()[q]] = 'Q';
  const knights = [
    [0, 1], [0, 2], [0, 3], [0, 4], [1, 2], //
    [1, 3], [1, 4], [2, 3], [2, 4], [3, 4],
  ];
  final e = empty();
  rank[e[knights[n][0]]] = 'N';
  rank[e[knights[n][1]]] = 'N';
  final rest = empty();
  rank[rest[0]] = 'R';
  rank[rest[1]] = 'K';
  rank[rest[2]] = 'R';
  return rank.join();
}

String chess960Fen(int id) {
  final white = chess960BackRank(id);
  final black = white.toLowerCase();
  return withAutoCastling('$black/pppppppp/8/8/8/8/PPPPPPPP/$white', 'w');
}

// ---------------------------------------------------------------------------
// Board helpers (odds / editor)
// ---------------------------------------------------------------------------

/// Builds a full FEN from a board FEN, giving castling rights to every
/// king/rook pair still on its back rank (outermost rook on each side), as in
/// Chess960. Rights use file letters (Shredder-FEN), which dartchess accepts.
String withAutoCastling(String boardFen, String turn, {bool castling = true}) {
  final board = dc.Board.parseFen(boardFen);
  final rights = StringBuffer();
  if (castling) {
    for (final side in dc.Side.values) {
      final rankIdx = side == dc.Side.white ? 0 : 7;
      final king = board.kingOf(side);
      if (king == null || king.rank != rankIdx) continue;
      int? left;
      int? right;
      for (var f = 0; f < 8; f++) {
        final sq = dc.Square(f + rankIdx * 8);
        final p = board.pieceAt(sq);
        if (p != null && p.color == side && p.role == dc.Role.rook) {
          if (f < king.file && left == null) left = f;
          if (f > king.file) right = f;
        }
      }
      final letters = <int>[?right, ?left];
      for (final f in letters) {
        final c = String.fromCharCode('a'.codeUnitAt(0) + f);
        rights.write(side == dc.Side.white ? c.toUpperCase() : c);
      }
    }
  }
  final r = rights.isEmpty ? '-' : rights.toString();
  return '$boardFen $turn $r - 0 1';
}

/// Removes pieces from [giver]'s side of the start position [fen].
String applyOdds(String fen, OddsPreset odds, dc.Side giver) {
  final parts = fen.split(' ');
  var board = dc.Board.parseFen(parts[0]);
  final backRank = giver == dc.Side.white ? 0 : 7;
  final pawnRank = giver == dc.Side.white ? 1 : 6;

  dc.Board removeFirst(dc.Board b, dc.Role role) {
    // Queen-side first (lowest file), back rank first.
    for (final rank in [backRank, pawnRank]) {
      for (var f = 0; f < 8; f++) {
        final sq = dc.Square(f + rank * 8);
        final p = b.pieceAt(sq);
        if (p != null && p.color == giver && p.role == role) {
          return b.removePieceAt(sq);
        }
      }
    }
    return b;
  }

  switch (odds) {
    case OddsPreset.none:
      return fen;
    case OddsPreset.pawn:
      final sq = dc.Square(5 + pawnRank * 8); // f-pawn
      final p = board.pieceAt(sq);
      board = (p != null && p.role == dc.Role.pawn && p.color == giver)
          ? board.removePieceAt(sq)
          : removeFirst(board, dc.Role.pawn);
    case OddsPreset.knight:
      board = removeFirst(board, dc.Role.knight);
    case OddsPreset.bishop:
      board = removeFirst(board, dc.Role.bishop);
    case OddsPreset.rook:
      board = removeFirst(board, dc.Role.rook);
    case OddsPreset.queen:
      board = removeFirst(board, dc.Role.queen);
    case OddsPreset.twoKnights:
      board = removeFirst(removeFirst(board, dc.Role.knight), dc.Role.knight);
    case OddsPreset.rookKnight:
      board = removeFirst(removeFirst(board, dc.Role.rook), dc.Role.knight);
    case OddsPreset.queenRook:
      board = removeFirst(removeFirst(board, dc.Role.queen), dc.Role.rook);
  }
  return withAutoCastling(board.fen, parts.length > 1 ? parts[1] : 'w');
}

/// Returns null if [fen] is a legal starting position, else an explanation.
String? validateFen(String fen) {
  try {
    dc.Chess.fromSetup(dc.Setup.parseFen(fen));
  } on dc.PositionSetupException catch (e) {
    return switch (e.cause) {
      dc.IllegalSetupCause.empty => 'The board is empty.',
      dc.IllegalSetupCause.kings => 'Each side needs exactly one king.',
      dc.IllegalSetupCause.oppositeCheck =>
        'The side not to move is in check.',
      dc.IllegalSetupCause.pawnsOnBackrank =>
        'Pawns cannot stand on the first or last rank.',
      dc.IllegalSetupCause.impossibleCheck => 'This check is impossible.',
      _ => 'Invalid position.',
    };
  } catch (_) {
    return 'Invalid FEN.';
  }
  final pos = dc.Chess.fromSetup(dc.Setup.parseFen(fen));
  if (pos.isGameOver) return 'The game would already be over.';
  return null;
}
