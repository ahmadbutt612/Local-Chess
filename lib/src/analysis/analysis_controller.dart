import 'dart:io';

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/foundation.dart';

import '../engine/stockfish.dart';
import '../library/game_record.dart';
import '../settings.dart';
import 'analysis_tree.dart';

/// State of the analysis board: the move tree, where we are in it, and the
/// engine analysing the current position.
class AnalysisController extends ChangeNotifier {
  AnalysisController(this.tree, {this.record, AnalysisNode? start})
      : current = start ?? tree.root.mainlineEnd,
        _gameUcis = List.unmodifiable(tree.mainlineUcis);

  final AnalysisTree tree;

  /// The moves of the game as it was opened. Moves added later (also after
  /// its last move) and "Make main line" don't change what was played.
  final List<String> _gameUcis;

  /// True while looking at a line that isn't part of the original game.
  /// Always false on an empty analysis board, where there is no game.
  bool get isOffGame {
    if (_gameUcis.isEmpty) return false;
    final path = current.path;
    if (path.length > _gameUcis.length) return true;
    for (var i = 0; i < path.length; i++) {
      if (path[i].move!.uci != _gameUcis[i]) return true;
    }
    return false;
  }

  /// The saved game this analysis belongs to, if any.
  final GameRecord? record;

  AnalysisNode current;

  StockfishEngine? _engine;
  StockfishEngine? _threat;
  bool engineStarting = false;
  String? engineError;
  bool _paused = false;
  bool _disposed = false;
  int _threads = 0, _hash = 0;

  AppSettings get _s => AppSettings.instance;

  bool get engineOn => _s.engineOn;
  String get engineName => _engine?.name ?? 'Stockfish 19';

  /// Analysis of the current position (null until the engine reports).
  EngineEval? get eval {
    final e = _engine?.eval.value;
    return e != null && e.fen == current.position.fen ? e : null;
  }

  /// The opponent's best reply if it were their move ("threat").
  PvLine? get threat {
    final e = _threat?.eval.value;
    if (e == null || !_s.showThreats || e.fen != _threatFen) return null;
    return e.best;
  }

  String? _threatFen;

  // ---------------------------------------------------------------- engine

  Future<void> startEngineIfWanted() async {
    if (_s.engineOn) await _startEngine();
  }

  Future<void> _startEngine() async {
    if (_engine != null || engineStarting || _disposed) return;
    engineStarting = true;
    engineError = null;
    notifyListeners();
    _threads = _s.engineThreads > 0 ? _s.engineThreads : StockfishEngine.defaultThreads;
    _hash = _s.engineHashMb > 0 ? _s.engineHashMb : StockfishEngine.defaultHashMb;
    final e = StockfishEngine(threads: _threads, hashMb: _hash);
    final ok = await e.start();
    engineStarting = false;
    if (_disposed) {
      await e.dispose();
      return;
    }
    if (!ok) {
      engineError = Platform.isAndroid &&
              (e.error.value ?? '').contains('not included')
          ? 'Stockfish needs a phone with 64-bit Android. This device runs '
              '32-bit Android, so analysis is not available on it.'
          : e.error.value;
      await e.dispose();
      notifyListeners();
      return;
    }
    _engine = e;
    e.eval.addListener(notifyListeners);
    e.error.addListener(_onEngineError);
    _analyze();
    notifyListeners();
  }

  void _onEngineError() {
    final err = _engine?.error.value;
    if (err == null) return;
    engineError = err;
    _stopEngines();
    notifyListeners();
  }

  Future<void> _startThreat() async {
    if (_threat != null || _disposed) return;
    final t = StockfishEngine(threads: 1, hashMb: 16);
    if (!await t.start() || _disposed) {
      await t.dispose();
      return;
    }
    _threat = t;
    t.eval.addListener(notifyListeners);
    _analyzeThreat();
  }

  void _stopEngines() {
    final e = _engine, t = _threat;
    _engine = null;
    _threat = null;
    e?.eval.removeListener(notifyListeners);
    e?.error.removeListener(_onEngineError);
    t?.eval.removeListener(notifyListeners);
    e?.dispose();
    t?.dispose();
  }

  Future<void> setEngineOn(bool on) async {
    _s.engineOn = on;
    _s.save();
    if (on) {
      engineError = null;
      await _startEngine();
    } else {
      _stopEngines();
      notifyListeners();
    }
  }

  /// Engine settings changed (lines, depth, threads, hash, threats).
  Future<void> settingsChanged() async {
    final threads = _s.engineThreads > 0 ? _s.engineThreads : StockfishEngine.defaultThreads;
    final hash = _s.engineHashMb > 0 ? _s.engineHashMb : StockfishEngine.defaultHashMb;
    if (_engine != null && (threads != _threads || hash != _hash)) {
      _stopEngines();
      await _startEngine();
      return;
    }
    _analyze();
    notifyListeners();
  }

  /// App went to the background: stop burning the battery.
  void pause() {
    _paused = true;
    _engine?.stop();
    _threat?.stop();
  }

  void resume() {
    _paused = false;
    _analyze();
  }

  void _analyze() {
    if (_paused || _disposed) return;
    final pos = current.position;
    final e = _engine;
    if (e != null) {
      if (pos.isGameOver) {
        e.stop();
      } else {
        e.analyze(AnalysisRequest(
          rootFen: tree.rootFen,
          moves: [for (final n in current.path) n.move!.uci],
          fen: pos.fen,
          turn: pos.turn,
          multiPv: _s.engineLines.clamp(1, 5),
          depth: _s.engineDepth > 0 ? _s.engineDepth : null,
        ));
      }
    }
    _analyzeThreat();
  }

  /// Threats: what would the opponent play if it were their turn?
  void _analyzeThreat() {
    if (_paused || _disposed) return;
    final pos = current.position;
    if (_engine != null && _s.showThreats) {
      if (_threat == null) {
        _startThreat();
        return;
      }
      final fen = _nullMoveFen(pos);
      _threatFen = fen;
      if (fen == null) {
        _threat!.stop();
      } else {
        _threat!.analyze(AnalysisRequest(
          rootFen: fen,
          moves: const [],
          fen: fen,
          turn: pos.turn.opposite,
          multiPv: 1,
          depth: 18,
        ));
      }
    } else if (_threat != null) {
      _threat!.stop();
    }
  }

  /// Same position with the other side to move, or null if that's illegal
  /// (side to move in check) or the game is over.
  static String? _nullMoveFen(dc.Position pos) {
    if (pos.isCheck || pos.isGameOver) return null;
    final parts = pos.fen.split(' ');
    if (parts.length < 6) return null;
    parts[1] = parts[1] == 'w' ? 'b' : 'w';
    parts[3] = '-';
    final fen = parts.join(' ');
    try {
      dc.Chess.fromSetup(dc.Setup.parseFen(fen));
      return fen;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ navigation

  void goTo(AnalysisNode node) {
    if (identical(node, current)) return;
    current = node;
    _analyze();
    notifyListeners();
  }

  void back() {
    final p = current.parent;
    if (p != null) goTo(p);
  }

  void forward() {
    if (current.children.isNotEmpty) goTo(current.children.first);
  }

  void toStart() => goTo(tree.root);

  /// End of the line we're on.
  void toEnd() => goTo(current.mainlineEnd);

  bool get canBack => current.parent != null;
  bool get canForward => current.children.isNotEmpty;

  /// A move made on the board. Returns true if it was legal.
  bool playMove(cg.Move move) {
    final from = dc.Square.parse(move.from), to = dc.Square.parse(move.to);
    if (from == null || to == null) return false;
    final m = dc.NormalMove(
      from: from,
      to: to,
      promotion: move.promotion == null ? null : dc.Role.values.byName(move.promotion!.name),
    );
    final pos = current.position;
    final normalized = pos.normalizeMove(m);
    if (normalized is! dc.NormalMove || !pos.isLegal(normalized)) return false;
    goTo(current.addMove(normalized));
    return true;
  }

  /// Plays engine moves ([ucis], from the current position) up to [count].
  void playLine(List<String> ucis, int count) {
    var node = current;
    for (final uci in ucis.take(count)) {
      final m = dc.Move.parse(uci);
      if (m is! dc.NormalMove || !node.position.isLegal(m)) break;
      node = node.addMove(m);
    }
    goTo(node);
  }

  void deleteFrom(AnalysisNode node) {
    if (node.isRoot) return;
    // Moving out of the deleted part first.
    for (AnalysisNode? n = current; n != null; n = n.parent) {
      if (identical(n, node)) {
        current = node.parent!;
        break;
      }
    }
    tree.delete(node);
    _analyze();
    notifyListeners();
  }

  void makeMainline(AnalysisNode node) {
    tree.makeMainline(node);
    notifyListeners();
  }

  void promote(AnalysisNode node) {
    tree.promote(node);
    notifyListeners();
  }

  /// Turns engine UCI moves into SAN with move numbers ("12. Nf3 Nc6 13. d4").
  static List<(String number, String san, String uci)> lineSan(
      dc.Position from, List<String> ucis,
      {int max = 12}) {
    final out = <(String, String, String)>[];
    var pos = from;
    for (final uci in ucis.take(max)) {
      final m = dc.Move.parse(uci);
      if (m == null || !pos.isLegal(m)) break;
      final number = pos.turn == dc.Side.white
          ? '${pos.fullmoves}.'
          : (out.isEmpty ? '${pos.fullmoves}...' : '');
      final (next, san) = pos.makeSan(m);
      out.add((number, san, uci));
      pos = next;
    }
    return out;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopEngines();
    super.dispose();
  }
}
