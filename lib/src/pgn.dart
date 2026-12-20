import 'package:dartchess/dartchess.dart' as dc;

import 'analysis/analysis_tree.dart';
import 'library/game_record.dart';
import 'models.dart';

/// Why a PGN couldn't be imported, in words for the player.
class PgnImportException implements Exception {
  PgnImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One game read from a PGN.
class ImportedGame {
  ImportedGame(this.tree);
  final AnalysisTree tree;

  Map<String, String> get headers => tree.headers;
  String get white => _name(headers['White'], 'White');
  String get black => _name(headers['Black'], 'Black');
  String get result => headers['Result'] ?? '*';
  int get moveCount => tree.root.mainlineEnd.ply;
  String get title => '$white vs $black';

  static String _name(String? v, String fallback) =>
      v == null || v.trim().isEmpty || v == '?' ? fallback : v.trim();
}

// ===========================================================================
// Export
// ===========================================================================

String _two(int n) => n.toString().padLeft(2, '0');

String _pgnDate(DateTime d) => '${d.year}.${_two(d.month)}.${_two(d.day)}';

String _pgnTimeControl(TimeControl t) =>
    t.unlimited ? '-' : '${t.baseMs ~/ 1000}+${t.incMs ~/ 1000}';

/// Standard PGN headers for a game played in the app.
Map<String, String> recordHeaders(GameRecord r) {
  final h = <String, String>{
    'Event': r.imported ? 'Imported game' : 'Local Chess game',
    'Site': 'Local Chess',
    'Date': _pgnDate(r.date),
    'Round': '-',
    'White': r.white,
    'Black': r.black,
    'Result': r.result,
  };
  final w = r.whiteTime, b = r.blackTime;
  if (w != null && b != null) {
    if (w == b) {
      h['TimeControl'] = _pgnTimeControl(w);
    } else {
      h['TimeControl'] = '-';
      h['WhiteTimeControl'] = _pgnTimeControl(w);
      h['BlackTimeControl'] = _pgnTimeControl(b);
    }
  }
  if (r.isChess960Like) h['Variant'] = 'Chess960';
  if (r.startFen != kStandardFen) {
    h['SetUp'] = '1';
    h['FEN'] = r.startFen;
  }
  if (r.endReason != null) {
    h['Termination'] = switch (r.endReason!) {
      EndReason.timeout || EndReason.timeoutVsInsufficient => 'Time forfeit',
      EndReason.opponentLeft => 'Abandoned',
      EndReason.aborted => 'Unterminated',
      _ => 'Normal',
    };
  }
  if (r.oddsText != null) h['Annotator'] = r.oddsText!;
  return h;
}

/// The analysis tree of a saved game (imported games keep their variations).
AnalysisTree treeFromRecord(GameRecord r) {
  if (r.pgn != null) {
    try {
      final games = importPgn(r.pgn!);
      if (games.isNotEmpty) return games.first.tree;
    } catch (_) {}
  }
  final tree = AnalysisTree.fromFen(r.startFen, headers: recordHeaders(r));
  var node = tree.root;
  for (var i = 0; i < r.moves.length; i++) {
    final m = dc.NormalMove.fromUci(r.moves[i]);
    if (!node.position.isLegal(m)) break;
    node = node.addMove(m);
    final ms = i < r.clocks.length ? r.clocks[i] : null;
    if (ms != null) node.clock = Duration(milliseconds: ms);
  }
  return tree;
}

/// A saved-game record for an imported game or analysis (keeps its full
/// PGN, variations included).
GameRecord recordFromTree(AnalysisTree tree, {required String id}) {
  final h = tree.headers;
  final mainline = tree.root.mainlineEnd.path;
  String name(String? v, String fallback) =>
      v == null || v.trim().isEmpty || v == '?' ? fallback : v.trim();
  final d = RegExp(r'^(\d{4})\.(\d{2})\.(\d{2})$').firstMatch(h['Date'] ?? '');
  return GameRecord(
    id: id,
    date: (d == null ? null : DateTime.tryParse('${d[1]}-${d[2]}-${d[3]}')) ??
        DateTime.now(),
    white: name(h['White'], 'White'),
    black: name(h['Black'], 'Black'),
    startFen: tree.rootFen,
    moves: [for (final n in mainline) n.move!.uci],
    clocks: [for (final n in mainline) n.clock?.inMilliseconds],
    variant: tree.isChess960Like ? Variant.chess960 : Variant.standard,
    label: tree.isChess960Like ? 'Chess960' : 'Standard',
    result: h['Result'] ?? '*',
    resultText: h['Termination'],
    imported: true,
    pgn: treeToPgn(tree),
  );
}

String recordToPgn(GameRecord r) =>
    r.pgn != null && r.imported ? r.pgn!.trim() : treeToPgn(treeFromRecord(r));

/// PGN with all variations, comments, NAGs and clock times.
String treeToPgn(AnalysisTree tree) {
  final headers = <String, String>{
    'Event': '?',
    'Site': '?',
    'Date': '????.??.??',
    'Round': '?',
    'White': '?',
    'Black': '?',
    'Result': '*',
    ...tree.headers,
  };
  final rootFen = tree.rootFen;
  if (rootFen != kStandardFen) {
    headers['SetUp'] = '1';
    headers['FEN'] = rootFen;
  } else {
    headers.remove('SetUp');
    headers.remove('FEN');
  }
  final pgnRoot = dc.PgnNode<dc.PgnNodeData>();
  void build(AnalysisNode from, dc.PgnNode<dc.PgnNodeData> to) {
    for (final child in from.children) {
      final text = child.comments.join(' ').trim();
      // Clock times to a tenth of a second, like chess.com ("0:04:54.9").
      final clock = child.clock == null
          ? null
          : Duration(milliseconds: (child.clock!.inMilliseconds / 100).round() * 100);
      final comment = dc.PgnComment(
        text: text.isEmpty ? null : text,
        clock: clock,
      ).makeComment();
      final node = dc.PgnChildNode(dc.PgnNodeData(
        san: child.san!,
        comments: comment.isEmpty ? null : [comment],
        nags: child.nags.isEmpty ? null : List.of(child.nags),
      ));
      to.children.add(node);
      build(child, node);
    }
  }

  build(tree.root, pgnRoot);
  return dc.PgnGame(headers: headers, moves: pgnRoot, comments: const [])
      .makePgn()
      .trim();
}

/// File name for an exported game: "White_vs_Black_2026-12-20.pgn".
String pgnFileName(Map<String, String> headers) {
  String clean(String? s) => (s ?? '')
      .replaceAll(RegExp(r'[^A-Za-z0-9_\- ]'), '')
      .trim()
      .replaceAll(' ', '_');
  final w = clean(headers['White']), b = clean(headers['Black']);
  final date = (headers['Date'] ?? '').replaceAll('.', '-').replaceAll('?', '');
  final parts = [
    if (w.isNotEmpty && b.isNotEmpty) '${w}_vs_$b' else 'game',
    if (date.length == 10) date,
  ];
  return '${parts.join('_')}.pgn';
}

// ===========================================================================
// Import
// ===========================================================================

final _headerLine = RegExp(r'^\[([A-Za-z0-9_]+)\s+"((?:[^"\\]|\\.)*)"\s*\]$');
final _sanToken = RegExp(
    r'^(?:[NBKRQ]?[a-h]?[1-8]?[-x]?[a-h][1-8](?:=?[NBRQ])?|O-O-O|O-O|0-0-0|0-0)[+#]?(?:[!?]{1,2})?$');
final _moveNumber = RegExp(r'^\d+\.+');
final _nag = RegExp(r'^\$\d{1,3}$');
final _annotation = RegExp(r'^[!?]{1,2}$');
const _results = {'1-0', '0-1', '1/2-1/2', '*'};

/// Reads one or more games. Every game is checked strictly: well-formed
/// headers, nothing but moves/comments/annotations in the move text, a valid
/// starting position, and every move (variations included) legal.
///
/// Returns the valid games. Throws [PgnImportException] if there are none;
/// [skipped] receives the reasons other games were rejected.
List<ImportedGame> importPgn(String text, {List<String>? skipped}) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (normalized.isEmpty) {
    throw PgnImportException('There is nothing to import. Paste a PGN first.');
  }
  final chunks = normalized
      .split(RegExp(r'\n\s*\n(?=\s*\[)'))
      .map((c) => c.trim())
      .where((c) => c.isNotEmpty)
      .toList();
  final games = <ImportedGame>[];
  final errors = <String>[];
  for (var i = 0; i < chunks.length && games.length < 500; i++) {
    try {
      games.add(_importOne(chunks[i]));
    } on PgnImportException catch (e) {
      errors.add(chunks.length > 1 ? 'Game ${i + 1}: ${e.message}' : e.message);
    }
  }
  skipped?.addAll(errors);
  if (games.isEmpty) {
    throw PgnImportException(errors.isEmpty ? 'No games found.' : errors.first);
  }
  return games;
}

ImportedGame _importOne(String pgn) {
  // ---- headers and move text
  final lines = pgn.split('\n');
  final headers = <String, String>{};
  var i = 0;
  for (; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty || line.startsWith('%')) continue;
    if (!line.startsWith('[')) break;
    final m = _headerLine.firstMatch(line);
    if (m == null) {
      throw PgnImportException('This header line is not valid PGN: $line');
    }
    headers[m.group(1)!] =
        m.group(2)!.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
  }
  final movetext = lines.sublist(i).where((l) => !l.trimLeft().startsWith('%')).join('\n');
  final syntax = _movetextError(movetext);
  if (syntax != null) throw PgnImportException(syntax);

  // ---- starting position
  dc.Position start;
  try {
    start = dc.PgnGame.startingPosition(headers);
  } on dc.PositionSetupException catch (e) {
    if (e == dc.PositionSetupException.variant) {
      throw PgnImportException(
          'Only standard chess and Chess960 games can be imported (this one is "${headers['Variant']}").');
    }
    throw PgnImportException('The starting position (FEN) in this PGN is not a legal position.');
  } catch (_) {
    throw PgnImportException('The starting position (FEN) in this PGN is not valid.');
  }
  if (start is! dc.Chess) {
    throw PgnImportException('Only standard chess and Chess960 games can be imported.');
  }

  // ---- moves (dartchess does the tokenising; legality is checked here)
  final parsed = dc.PgnGame.parsePgn(pgn, initHeaders: dc.PgnGame.emptyHeaders);
  if (parsed.moves.children.isEmpty && !headers.containsKey('FEN')) {
    throw PgnImportException('No moves found in this PGN.');
  }
  final tree = AnalysisTree(AnalysisNode.root(start), headers: headers);
  _addChildren(parsed.moves, tree.root);
  return ImportedGame(tree);
}

void _addChildren(dc.PgnNode<dc.PgnNodeData> from, AnalysisNode to) {
  for (final child in from.children) {
    final san = child.data.san;
    final move = to.position.parseSan(san);
    if (move is! dc.NormalMove) {
      final p = to.position;
      final number = '${p.fullmoves}${p.turn == dc.Side.white ? '.' : '...'}';
      final where = to.isMainline ? '' : ' (in a variation)';
      throw PgnImportException(
          'Move $number $san$where is not a legal move in that position.');
    }
    final next = to.addMove(move);
    for (final c in child.data.comments ?? const <String>[]) {
      final pc = dc.PgnComment.fromPgn(c);
      final text = pc.text?.trim();
      if (text != null && text.isNotEmpty) next.comments.add(text);
      if (pc.clock != null) next.clock = pc.clock;
    }
    next.nags.addAll(child.data.nags ?? const []);
    _addChildren(child, next);
  }
}

/// Checks that the move text contains only PGN tokens.
String? _movetextError(String text) {
  final buf = StringBuffer();
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (ch == '{') {
      final end = text.indexOf('}', i + 1);
      if (end < 0) return 'A comment starting with "{" is never closed.';
      buf.write(' ');
      i = end;
    } else if (ch == ';') {
      final end = text.indexOf('\n', i + 1);
      buf.write(' ');
      if (end < 0) break;
      i = end;
    } else if (ch == '(' || ch == ')') {
      depth += ch == '(' ? 1 : -1;
      if (depth < 0) return 'A variation is closed with ")" but was never opened.';
      buf.write(' ');
    } else if (ch == '}') {
      return 'Found "}" without a matching "{".';
    } else {
      buf.write(ch);
    }
  }
  if (depth != 0) return 'A variation opened with "(" is never closed.';
  var sawResult = false;
  for (var token in buf.toString().split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    if (sawResult) return 'There is text after the game result: "$token".';
    if (_results.contains(token) || token == '½-½') {
      sawResult = true;
      continue;
    }
    token = token.replaceFirst(_moveNumber, '');
    if (token.isEmpty) continue;
    if (_sanToken.hasMatch(token) || _nag.hasMatch(token) || _annotation.hasMatch(token)) {
      continue;
    }
    if (token == '--' || token == 'Z0') {
      return 'Null moves ("$token") are not supported.';
    }
    final shown = token.length > 24 ? '${token.substring(0, 24)}…' : token;
    return '"$shown" is not a move. Check the PGN text.';
  }
  return null;
}
