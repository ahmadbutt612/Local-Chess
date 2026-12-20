import 'package:dartchess/dartchess.dart' as dc;

/// Premoves (moves queued during the opponent's turn), chess.com style: the
/// queued moves are shown on a "virtual" board, and each one is played the
/// moment it becomes your turn, if it is legal then. If one isn't, the whole
/// queue is cancelled.

enum PremoveMode {
  off('Off'),
  single('One move'),
  multiple('Multiple');

  const PremoveMode(this.label);
  final String label;
}

/// Squares the piece on [from] might be able to reach later, ignoring whose
/// turn it is. Own pieces block sliding moves (they won't move away by
/// themselves) but their square is allowed, for recaptures; enemy pieces
/// don't block (they may move or be captured first).
Set<dc.Square> premoveTargets(
  dc.Board board,
  dc.Square from, {
  required dc.Castles castles,
  required bool chess960,
}) {
  final piece = board.pieceAt(from);
  if (piece == null) return const {};
  final side = piece.color;
  final out = <dc.Square>{};
  final f0 = from.file, r0 = from.rank;

  bool ownAt(int f, int r) =>
      board.pieceAt(dc.Square(f + r * 8))?.color == side;
  bool onBoard(int f, int r) => f >= 0 && f < 8 && r >= 0 && r < 8;

  void ray(int df, int dr) {
    var f = f0 + df, r = r0 + dr;
    while (onBoard(f, r)) {
      out.add(dc.Square(f + r * 8));
      if (ownAt(f, r)) break;
      f += df;
      r += dr;
    }
  }

  void step(int df, int dr) {
    final f = f0 + df, r = r0 + dr;
    if (onBoard(f, r)) out.add(dc.Square(f + r * 8));
  }

  switch (piece.role) {
    case dc.Role.pawn:
      final dir = side == dc.Side.white ? 1 : -1;
      final startRank = side == dc.Side.white ? 1 : 6;
      if (onBoard(f0, r0 + dir) && !ownAt(f0, r0 + dir)) {
        out.add(dc.Square(f0 + (r0 + dir) * 8));
        if (r0 == startRank && !ownAt(f0, r0 + 2 * dir)) {
          out.add(dc.Square(f0 + (r0 + 2 * dir) * 8));
        }
      }
      step(-1, dir);
      step(1, dir);
    case dc.Role.knight:
      for (final (df, dr) in const [
        (1, 2), (2, 1), (2, -1), (1, -2), //
        (-1, -2), (-2, -1), (-2, 1), (-1, 2),
      ]) {
        step(df, dr);
      }
    case dc.Role.bishop:
      for (final (df, dr) in const [(1, 1), (1, -1), (-1, 1), (-1, -1)]) {
        ray(df, dr);
      }
    case dc.Role.rook:
      for (final (df, dr) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        ray(df, dr);
      }
    case dc.Role.queen:
      for (final (df, dr) in const [
        (1, 1), (1, -1), (-1, 1), (-1, -1), //
        (1, 0), (-1, 0), (0, 1), (0, -1),
      ]) {
        ray(df, dr);
      }
    case dc.Role.king:
      for (var df = -1; df <= 1; df++) {
        for (var dr = -1; dr <= 1; dr++) {
          if (df != 0 || dr != 0) step(df, dr);
        }
      }
      // Castling, while the king and that rook are still at home.
      final backRank = side == dc.Side.white ? 0 : 7;
      if (r0 == backRank) {
        for (final cs in dc.CastlingSide.values) {
          final rook = castles.rookOf(side, cs);
          if (rook == null) continue;
          final rp = board.pieceAt(rook);
          if (rp?.role != dc.Role.rook || rp?.color != side) continue;
          out.add(rook); // king onto rook (always works, needed in 960)
          if (!chess960) {
            final file = cs == dc.CastlingSide.king ? 6 : 2;
            out.add(dc.Square(file + backRank * 8));
          }
        }
      }
  }
  out.remove(from);
  return out;
}

/// Whether [m] is a castling move on [board] (king onto own rook, or the
/// king moving two files along its back rank).
bool isCastlingMove(dc.Board board, dc.NormalMove m) {
  final piece = board.pieceAt(m.from);
  if (piece?.role != dc.Role.king) return false;
  final target = board.pieceAt(m.to);
  if (target?.role == dc.Role.rook && target?.color == piece!.color) {
    return true;
  }
  return m.from.rank == m.to.rank && (m.from.file - m.to.file).abs() == 2;
}

/// Applies a queued move to the virtual board (no legality checks).
dc.Board applyPremove(dc.Board board, dc.NormalMove m, dc.Castles castles) {
  final piece = board.pieceAt(m.from);
  if (piece == null) return board;
  final side = piece.color;
  if (isCastlingMove(board, m)) {
    final kingSide = m.to.file > m.from.file;
    final cs = kingSide ? dc.CastlingSide.king : dc.CastlingSide.queen;
    final target = board.pieceAt(m.to);
    final rookSq = (target?.role == dc.Role.rook && target?.color == side)
        ? m.to
        : castles.rookOf(side, cs);
    final rank = m.from.rank;
    var b = board.removePieceAt(m.from);
    dc.Piece? rook;
    if (rookSq != null) {
      rook = b.pieceAt(rookSq);
      b = b.removePieceAt(rookSq);
    }
    b = b.setPieceAt(dc.Square((kingSide ? 6 : 2) + rank * 8), piece);
    if (rook != null) {
      b = b.setPieceAt(dc.Square((kingSide ? 5 : 3) + rank * 8), rook);
    }
    return b;
  }
  var moved = piece;
  final lastRank = side == dc.Side.white ? 7 : 0;
  if (piece.role == dc.Role.pawn && m.to.rank == lastRank) {
    moved = dc.Piece(color: side, role: m.promotion ?? dc.Role.queen, promoted: true);
  }
  return board.removePieceAt(m.from).setPieceAt(m.to, moved);
}

/// Turns a queued move into the real move to try now: promotions default to
/// a queen, castling is normalized. Returns null if it isn't legal.
dc.NormalMove? resolvePremove(dc.Position pos, dc.NormalMove m) {
  final piece = pos.board.pieceAt(m.from);
  if (piece == null || piece.color != pos.turn) return null;
  var move = m;
  final lastRank = piece.color == dc.Side.white ? 7 : 0;
  if (piece.role == dc.Role.pawn && m.to.rank == lastRank && m.promotion == null) {
    move = dc.NormalMove(from: m.from, to: m.to, promotion: dc.Role.queen);
  }
  final normalized = pos.normalizeMove(move);
  if (normalized is! dc.NormalMove || !pos.isLegal(normalized)) return null;
  return normalized;
}
