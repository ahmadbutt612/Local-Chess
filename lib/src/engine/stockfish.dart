import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/foundation.dart';

import '../platform.dart';

/// One principal variation reported by the engine. Scores are from White's
/// point of view (positive = good for White).
@immutable
class PvLine {
  const PvLine({
    required this.multipv,
    required this.depth,
    required this.moves,
    this.cp,
    this.mate,
  });

  final int multipv;
  final int depth;

  /// Centipawns (White's view), or null when [mate] is set.
  final int? cp;

  /// Moves to mate: positive = White mates, negative = Black mates.
  final int? mate;

  /// UCI moves starting from the analysed position (castling as king takes
  /// rook, the same convention the rest of the app uses).
  final List<String> moves;

  /// "+1.24", "-0.30", "M3", "-M5".
  String get label {
    if (mate != null) return mate! > 0 ? 'M${mate!}' : '-M${-mate!}';
    final v = (cp ?? 0) / 100;
    return v > 0 ? '+${v.toStringAsFixed(2)}' : v.toStringAsFixed(2);
  }

  /// White's winning chances from -1 to 1 (lichess' formula), for the bar.
  double get whiteChances {
    if (mate != null) return mate! > 0 ? 1 : -1;
    final c = (cp ?? 0).clamp(-1000, 1000);
    return 2 / (1 + math.exp(-0.00368208 * c)) - 1;
  }
}

/// The engine's current view of one position.
@immutable
class EngineEval {
  const EngineEval({
    required this.fen,
    required this.depth,
    required this.lines,
    this.nodes = 0,
    this.nps = 0,
    this.finished = false,
  });

  /// The analysed position.
  final String fen;
  final int depth;
  final List<PvLine> lines;
  final int nodes;
  final int nps;

  /// The search reached its depth limit and stopped.
  final bool finished;

  PvLine? get best => lines.isEmpty ? null : lines.first;
}

/// What to analyse: the game's start position plus the moves played, so the
/// engine knows about repetitions.
@immutable
class AnalysisRequest {
  const AnalysisRequest({
    required this.rootFen,
    required this.moves,
    required this.fen,
    required this.turn,
    this.multiPv = 3,
    this.depth,
  });

  final String rootFen;
  final List<String> moves;

  /// FEN of the position after [moves] (to label results).
  final String fen;
  final dc.Side turn;
  final int multiPv;

  /// Stop at this depth; null = until stopped.
  final int? depth;
}

/// Runs the bundled Stockfish program and speaks UCI to it.
class StockfishEngine {
  StockfishEngine({required this.threads, required this.hashMb});

  final int threads;
  final int hashMb;

  Process? _process;
  StreamSubscription<String>? _out;
  final _uciOk = Completer<void>();
  Completer<void>? _readyOk;
  String? name;

  /// Latest analysis (null while nothing has been found yet).
  final ValueNotifier<EngineEval?> eval = ValueNotifier(null);

  /// Set when the engine can't run (missing file, crashed...).
  final ValueNotifier<String?> error = ValueNotifier(null);

  bool _searching = false;
  bool _stopSent = false;
  AnalysisRequest? _current;
  AnalysisRequest? _next;
  int _multiPv = 1;
  final Map<int, PvLine> _lines = {};
  int _nodes = 0, _nps = 0;
  Timer? _emitTimer;
  bool _disposed = false;

  bool get running => _process != null && !_disposed;

  static int get defaultThreads =>
      math.max(1, math.min(Platform.numberOfProcessors - 1, Platform.isAndroid ? 4 : 8));
  static int get defaultHashMb => Platform.isAndroid ? 64 : 256;

  /// Starts the program and waits for it to be ready. Returns false (and sets
  /// [error]) if it can't.
  Future<bool> start() async {
    final path = await NativeBridge.instance.stockfishPath();
    if (path == null) {
      error.value = 'Stockfish is not included in this build.';
      return false;
    }
    try {
      _process = await Process.start(path, const [],
          workingDirectory: File(path).parent.path);
    } catch (e) {
      error.value = 'Could not start Stockfish ($e).';
      return false;
    }
    final p = _process!;
    _out = p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onError: (_) {});
    p.stderr.drain<void>().catchError((_) {});
    final exited = Completer<int>();
    p.exitCode.then((code) {
      if (!exited.isCompleted) exited.complete(code);
      if (_disposed) return;
      _process = null;
      error.value = 'Stockfish stopped unexpectedly (code $code).';
    });
    try {
      _send('uci');
      // Fail fast if the program dies instead of answering (e.g. a CPU it
      // can't run on), rather than waiting for the timeout.
      final code = await Future.any<int?>([
        _uciOk.future.then((_) => null),
        exited.future,
      ]).timeout(const Duration(seconds: 20));
      if (code != null) {
        error.value = 'Stockfish could not run on this device (it exited with code $code).';
        await dispose();
        return false;
      }
      _send('setoption name Threads value $threads');
      _send('setoption name Hash value $hashMb');
      // King-takes-rook castling notation, like the rest of the app (and
      // needed for Chess960 / custom positions).
      _send('setoption name UCI_Chess960 value true');
      await _isReady();
      return true;
    } on TimeoutException {
      error.value = 'Stockfish did not start in time. Try turning analysis off and on.';
      await dispose();
      return false;
    } catch (e) {
      error.value = 'Stockfish did not start ($e).';
      await dispose();
      return false;
    }
  }

  Future<void> _isReady() async {
    _readyOk = Completer<void>();
    _send('isready');
    await _readyOk!.future.timeout(const Duration(seconds: 30));
  }

  void _send(String cmd) {
    try {
      _process?.stdin.writeln(cmd);
    } catch (_) {}
  }

  /// Analyse a new position. Any running search is stopped first; results of
  /// the old search are dropped.
  void analyze(AnalysisRequest request) {
    if (!running) return;
    _next = request;
    if (_searching) {
      if (!_stopSent) {
        _stopSent = true;
        _send('stop');
      }
    } else {
      _startNext();
    }
  }

  /// Stop searching (keeps the last result on screen).
  void stop() {
    _next = null;
    if (_searching && !_stopSent) {
      _stopSent = true;
      _send('stop');
    }
  }

  void _startNext() {
    final r = _next;
    if (r == null || !running) return;
    _next = null;
    _current = r;
    _lines.clear();
    _nodes = _nps = 0;
    eval.value = null;
    if (r.multiPv != _multiPv) {
      _multiPv = r.multiPv;
      _send('setoption name MultiPV value ${r.multiPv}');
    }
    final moves = r.moves.isEmpty ? '' : ' moves ${r.moves.join(' ')}';
    _send('position fen ${r.rootFen}$moves');
    _send(r.depth == null ? 'go infinite' : 'go depth ${r.depth}');
    _searching = true;
    _stopSent = false;
  }

  void _onLine(String line) {
    if (line.startsWith('info ')) {
      if (_searching && !_stopSent) _parseInfo(line);
    } else if (line.startsWith('bestmove')) {
      final finishedNaturally = !_stopSent;
      _searching = false;
      _stopSent = false;
      if (_next != null) {
        _startNext();
      } else if (finishedNaturally && _current != null) {
        _emit(finished: true);
      }
    } else if (line == 'uciok') {
      if (!_uciOk.isCompleted) _uciOk.complete();
    } else if (line == 'readyok') {
      if (_readyOk != null && !_readyOk!.isCompleted) _readyOk!.complete();
    } else if (line.startsWith('id name ')) {
      name = line.substring(8).trim();
    }
  }

  void _parseInfo(String line) {
    final r = _current;
    if (r == null) return;
    final t = line.split(' ');
    int? depth, cp, mate;
    var multipv = 1;
    var bound = false;
    List<String>? pv;
    for (var i = 1; i < t.length; i++) {
      switch (t[i]) {
        case 'depth':
          depth = int.tryParse(t[++i]);
        case 'multipv':
          multipv = int.tryParse(t[++i]) ?? 1;
        case 'score':
          if (i + 2 < t.length) {
            if (t[i + 1] == 'cp') cp = int.tryParse(t[i + 2]);
            if (t[i + 1] == 'mate') mate = int.tryParse(t[i + 2]);
            i += 2;
            if (i + 1 < t.length &&
                (t[i + 1] == 'lowerbound' || t[i + 1] == 'upperbound')) {
              bound = true;
              i++;
            }
          }
        case 'nodes':
          _nodes = int.tryParse(t[++i]) ?? _nodes;
        case 'nps':
          _nps = int.tryParse(t[++i]) ?? _nps;
        case 'pv':
          pv = t.sublist(i + 1);
          i = t.length;
      }
    }
    if (depth == null || pv == null || pv.isEmpty || bound) return;
    if (cp == null && mate == null) return;
    final flip = r.turn == dc.Side.black;
    _lines[multipv] = PvLine(
      multipv: multipv,
      depth: depth,
      moves: pv,
      cp: cp == null ? null : (flip ? -cp : cp),
      mate: mate == null ? null : (flip ? -mate : mate),
    );
    // Lines beyond the current MultiPV can linger after lowering it.
    _lines.removeWhere((k, _) => k > r.multiPv);
    _emitTimer ??= Timer(const Duration(milliseconds: 90), () {
      _emitTimer = null;
      _emit();
    });
  }

  void _emit({bool finished = false}) {
    final r = _current;
    if (r == null || _disposed) return;
    if (_lines.isEmpty) return;
    final lines = _lines.values.toList()
      ..sort((a, b) => a.multipv.compareTo(b.multipv));
    eval.value = EngineEval(
      fen: r.fen,
      depth: lines.first.depth,
      lines: lines,
      nodes: _nodes,
      nps: _nps,
      finished: finished,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _emitTimer?.cancel();
    final p = _process;
    _process = null;
    if (p != null) {
      try {
        p.stdin.writeln('stop');
        p.stdin.writeln('quit');
        await p.stdin.flush().timeout(const Duration(milliseconds: 300));
      } catch (_) {}
      // Make sure it's gone (a stuck engine would keep using the CPU).
      Timer(const Duration(milliseconds: 800), () {
        try {
          p.kill();
        } catch (_) {}
      });
    }
    await _out?.cancel();
  }
}
