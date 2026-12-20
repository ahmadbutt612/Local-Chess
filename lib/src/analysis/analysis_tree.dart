import 'package:dartchess/dartchess.dart' as dc;

/// A position in the analysis tree. The first child is the main
/// continuation; any others are variations.
class AnalysisNode {
  AnalysisNode.root(this.position)
      : parent = null,
        move = null,
        san = null;

  AnalysisNode._(this.parent, this.position, this.move, this.san);

  final AnalysisNode? parent;

  /// Position after [move].
  final dc.Position position;

  /// Normalized move that led here (castling = king takes rook).
  final dc.NormalMove? move;
  final String? san;
  final List<AnalysisNode> children = [];

  /// Text comments (PGN {...} without the [%...] commands).
  final List<String> comments = [];

  /// PGN NAGs ($1 = !, $2 = ?, ...).
  final List<int> nags = [];

  /// Remaining clock of the player who made [move], if known.
  Duration? clock;

  bool get isRoot => parent == null;

  int get ply {
    var n = 0;
    for (var p = parent; p != null; p = p.parent) {
      n++;
    }
    return n;
  }

  /// Nodes from the first move down to this one.
  List<AnalysisNode> get path {
    final out = <AnalysisNode>[];
    for (AnalysisNode? n = this; n != null && !n.isRoot; n = n.parent) {
      out.add(n);
    }
    return out.reversed.toList();
  }

  /// True if this node is on the game's main line.
  bool get isMainline {
    for (AnalysisNode? n = this; n != null && n.parent != null; n = n.parent) {
      if (n.parent!.children.first != n) return false;
    }
    return true;
  }

  /// "12." for White's move, "12..." for Black's.
  String get moveNumberLabel {
    final before = parent!.position;
    return before.turn == dc.Side.white
        ? '${before.fullmoves}.'
        : '${before.fullmoves}...';
  }

  bool get isWhiteMove => parent!.position.turn == dc.Side.white;

  /// Child reached by [m], if it exists.
  AnalysisNode? childFor(dc.NormalMove m) {
    for (final c in children) {
      if (c.move == m) return c;
    }
    return null;
  }

  /// Plays [m] (must be legal) and returns the child, reusing an existing
  /// one. New moves go to the end, i.e. become a variation if a
  /// continuation already exists.
  AnalysisNode addMove(dc.NormalMove m) {
    final normalized = position.normalizeMove(m) as dc.NormalMove;
    final existing = childFor(normalized);
    if (existing != null) return existing;
    final (after, san) = position.makeSan(normalized);
    final child = AnalysisNode._(this, after, normalized, san);
    children.add(child);
    return child;
  }

  /// Follows first children to the end.
  AnalysisNode get mainlineEnd {
    var n = this;
    while (n.children.isNotEmpty) {
      n = n.children.first;
    }
    return n;
  }
}

/// A game (or analysis) with variations.
class AnalysisTree {
  AnalysisTree(this.root, {Map<String, String>? headers})
      : headers = headers ?? {};

  factory AnalysisTree.fromFen(String fen, {Map<String, String>? headers}) =>
      AnalysisTree(AnalysisNode.root(dc.Chess.fromSetup(dc.Setup.parseFen(fen))),
          headers: headers);

  final AnalysisNode root;

  /// PGN headers (White, Black, Event, ...).
  final Map<String, String> headers;

  String get rootFen => root.position.fen;

  /// Main line as UCI moves.
  List<String> get mainlineUcis =>
      [for (final n in root.mainlineEnd.path) n.move!.uci];

  /// True when castling must be shown/entered as "king onto rook" (Chess960
  /// or a custom start where the pieces aren't on their classical squares).
  bool get isChess960Like {
    final std = dc.Chess.initial.board.fen;
    final variant = (headers['Variant'] ?? '').toLowerCase();
    return root.position.board.fen != std ||
        variant.contains('960') ||
        variant.contains('fischer');
  }

  /// Removes [node] and everything after it.
  void delete(AnalysisNode node) {
    node.parent?.children.remove(node);
  }

  /// Makes the line through [node] the main line.
  void makeMainline(AnalysisNode node) {
    for (AnalysisNode? n = node; n != null && n.parent != null; n = n.parent) {
      final siblings = n.parent!.children;
      siblings.remove(n);
      siblings.insert(0, n);
    }
  }

  /// Moves [node]'s variation one step up among its siblings.
  void promote(AnalysisNode node) {
    final siblings = node.parent?.children;
    if (siblings == null) return;
    final i = siblings.indexOf(node);
    if (i <= 0) return;
    siblings
      ..removeAt(i)
      ..insert(i - 1, node);
  }
}
