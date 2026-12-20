import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';

import 'library/game_record.dart';
import 'library/game_store.dart';
import 'models.dart';
import 'net/connection.dart';
import 'net/host.dart';
import 'platform.dart';
import 'premove.dart';
import 'settings.dart';

/// Owns one network session (possibly several games via rematch).
///
/// Both players compute board outcomes (mate, stalemate, repetition…) on their
/// own. Events that cannot be derived from the moves (resign, time-out, draw
/// agreement, abort) are sent as a 'result'; the host is the tie-breaker.
class GameController extends ChangeNotifier {
  GameController.host({
    required HostLink this.hostLink,
    required GameSetup this.setup,
    required this.myName,
  })  : isHost = true,
        isLocal = false,
        link = hostLink {
    _init();
    hostLink!.joins.listen(_onGuestJoin);
  }

  GameController.guest({required this.link, required this.myName})
      : isHost = false,
        isLocal = false,
        hostLink = null,
        setup = null {
    _init();
  }

  /// Pass and play: both players on this device. [whiteName] plays White in
  /// the first game; colours swap on each rematch.
  GameController.local({
    required GameSetup this.setup,
    required String whiteName,
    required String blackName,
  })  : isHost = true,
        isLocal = true,
        hostLink = null,
        link = LocalLink(),
        myName = whiteName {
    opponentName = blackName;
    _init();
    startNewGame();
  }

  final bool isHost;

  /// Pass and play on one device (no network).
  final bool isLocal;
  final Link link;
  final HostLink? hostLink;
  final GameSetup? setup;
  final String myName;
  String opponentName = 'Opponent';

  // ---- game state ----
  GameInfo? info;
  final List<dc.Position> positions = [];
  final List<dc.NormalMove> moves = [];
  final List<String> sans = [];
  final List<cg.Move> displayMoves = [];
  final List<String> _repetitionKeys = [];

  /// Mover's remaining time after each move (null where unknown).
  final List<int?> moveClocks = [];
  GameResult? result;

  // ---- clocks ----
  int _whiteMs = 0;
  int _blackMs = 0;
  dc.Side? clockRunning;
  final Stopwatch _turnWatch = Stopwatch();
  Timer? _ticker;
  final Set<dc.Side> _lowTimeWarned = {};

  /// Lightweight notifier so only the clocks repaint every 100 ms.
  final ValueNotifier<int> clockTick = ValueNotifier(0);

  // ---- offers / status ----
  bool drawOfferedByMe = false;
  bool drawOfferedByOpponent = false;
  bool rematchByMe = false;
  bool rematchByOpponent = false;
  bool opponentLeft = false;
  DateTime? disconnectedSince;

  /// Short-lived message for a snackbar ("Draw offer declined" …).
  final ValueNotifier<String?> toast = ValueNotifier(null);

  /// Index into [positions] being viewed, or null for the live position.
  int? viewIndex;

  /// Moves queued during the opponent's turn (see premove.dart).
  final List<dc.NormalMove> premoves = [];

  // ---- saving to "My games" ----
  GameRecord? _record;
  int? _recordGame;
  Timer? _saveTimer;

  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _disposed = false;

  bool get hasGame => info != null;
  bool get connected => link.connected.value;
  dc.Side get myColor => isHost ? info!.hostColor : info!.hostColor.opposite;
  dc.Position get livePosition => positions.last;
  dc.Position get shownPosition => positions[viewIndex ?? positions.length - 1];
  bool get isLive => viewIndex == null;
  bool get isOver => result != null;
  bool get canAbort => hasGame && !isOver && moves.length < 2;
  bool get isMyTurn =>
      hasGame && (isLocal || livePosition.turn == myColor);

  void _init() {
    _sub = link.messages.listen(_onMessage);
    link.connected.addListener(_onConnectionChanged);
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  // ===========================================================================
  // Setting up games
  // ===========================================================================

  void _onGuestJoin(GuestJoin join) {
    opponentName = join.name;
    if (info == null) {
      hostLink!.locked = true;
      startNewGame();
    } else {
      // The same guest came back after a network hiccup.
      _sendSync();
      toast.value = '$opponentName reconnected';
    }
    notifyListeners();
  }

  /// Host only: creates the next game (colours swap on rematch).
  void startNewGame() {
    assert(isHost);
    final game = setup!.makeGame(previous: info);
    link.send({'t': 'start', 'game': game.toJson(), 'hostName': myName});
    _loadGame(game);
    NativeBridge.instance.play('notify');
  }

  void _loadGame(GameInfo game,
      {List<String> moveUcis = const [],
      int? whiteMs,
      int? blackMs,
      dc.Side? running,
      int elapsed = 0,
      GameResult? gameResult}) {
    // On a resync of the same game, keep the clock times already recorded.
    final sameGame = info?.number == game.number;
    final oldUcis = sameGame ? [for (final m in moves) m.uci] : const <String>[];
    final oldClocks = sameGame ? List<int?>.of(moveClocks) : const <int?>[];
    info = game;
    positions
      ..clear()
      ..add(dc.Chess.fromSetup(dc.Setup.parseFen(game.startFen)));
    moves.clear();
    sans.clear();
    displayMoves.clear();
    _repetitionKeys
      ..clear()
      ..add(_repKey(positions.first));
    result = null;
    drawOfferedByMe = drawOfferedByOpponent = false;
    rematchByMe = rematchByOpponent = false;
    viewIndex = null;
    premoves.clear();
    _lowTimeWarned.clear();
    moveClocks.clear();
    _whiteMs = game.whiteTime.baseMs;
    _blackMs = game.blackTime.baseMs;
    clockRunning = null;
    _turnWatch
      ..stop()
      ..reset();
    for (final uci in moveUcis) {
      final m = dc.NormalMove.fromUci(uci);
      if (!livePosition.isLegal(m)) break;
      final i = moves.length;
      _pushMove(m,
          silent: true,
          clockMs: i < oldUcis.length && oldUcis[i] == uci ? oldClocks[i] : null);
    }
    if (whiteMs != null) _whiteMs = whiteMs;
    if (blackMs != null) _blackMs = blackMs;
    if (_recordGame != game.number) {
      // A new game (not a resync of the current one).
      _flushSave();
      _record = null;
      _recordGame = game.number;
    }
    if (gameResult != null) {
      result = gameResult;
      clockRunning = null;
      _turnWatch.stop();
      _saveRecord(now: true);
    } else {
      _checkBoardOutcome(silent: true);
      if (running != null && result == null && !game.unlimited) {
        clockRunning = running;
        _turnWatch
          ..reset()
          ..start();
        if (running == dc.Side.white) {
          _whiteMs -= elapsed;
        } else {
          _blackMs -= elapsed;
        }
      }
    }
    notifyListeners();
  }

  Map<String, dynamic> _syncPayload() => {
        't': 'sync',
        'hostName': myName,
        'game': info!.toJson(),
        'moves': [for (final m in moves) m.uci],
        'wMs': _whiteMs,
        'bMs': _blackMs,
        'run': clockRunning == null ? null : sideCode(clockRunning!),
        'el': _turnWatch.elapsedMilliseconds,
        'result': result?.toJson(),
        'dH': isHost ? drawOfferedByMe : drawOfferedByOpponent,
        'dG': isHost ? drawOfferedByOpponent : drawOfferedByMe,
        'rH': isHost ? rematchByMe : rematchByOpponent,
        'rG': isHost ? rematchByOpponent : rematchByMe,
      };

  void _sendSync() {
    if (info != null) link.send(_syncPayload());
  }

  void _applySync(Map<String, dynamic> m) {
    opponentName = m['hostName'] as String? ?? opponentName;
    _loadGame(
      GameInfo.fromJson(m['game'] as Map<String, dynamic>),
      moveUcis: (m['moves'] as List).cast<String>(),
      whiteMs: (m['wMs'] as num).toInt(),
      blackMs: (m['bMs'] as num).toInt(),
      running: m['run'] == null ? null : sideFromCode(m['run'] as String),
      elapsed: (m['el'] as num? ?? 0).toInt(),
      gameResult: m['result'] == null
          ? null
          : GameResult.fromJson(m['result'] as Map<String, dynamic>),
    );
    drawOfferedByOpponent = m['dH'] == true;
    drawOfferedByMe = m['dG'] == true;
    rematchByOpponent = m['rH'] == true;
    rematchByMe = m['rG'] == true;
    notifyListeners();
  }

  // ===========================================================================
  // Moves
  // ===========================================================================

  static dc.NormalMove? _fromCg(cg.Move move) {
    final from = dc.Square.parse(move.from);
    final to = dc.Square.parse(move.to);
    if (from == null || to == null) return null;
    return dc.NormalMove(
      from: from,
      to: to,
      promotion: move.promotion == null
          ? null
          : dc.Role.values.byName(move.promotion!.name),
    );
  }

  /// Called by the board. Returns true if the move was played.
  bool playUserMove(cg.Move move) {
    if (!hasGame || isOver || !isLive || !isMyTurn || !connected) return false;
    final raw = _fromCg(move);
    if (raw == null) return false;
    final normalized = livePosition.normalizeMove(raw) as dc.NormalMove;
    if (!livePosition.isLegal(normalized)) return false;
    _playMove(normalized);
    return true;
  }

  /// Plays a legal move of mine: clocks, sending, sounds.
  void _playMove(dc.NormalMove normalized) {
    final mover = livePosition.turn;
    final clockWasRunning = moves.length >= 2 && !info!.unlimited;
    if (clockWasRunning) {
      final tc = info!.timeOf(mover);
      final left = _remaining(mover) + tc.incMs;
      _setMs(mover, left);
    }
    _pushMove(normalized,
        clockMs: info!.unlimited ? null : math.max(0, _msOf(mover)));
    drawOfferedByOpponent = false; // moving declines a pending offer
    link.send({
      't': 'move',
      'uci': normalized.uci,
      'ply': moves.length,
      'wMs': _whiteMs,
      'bMs': _blackMs,
    });
    _afterMove();
  }

  void _onRemoteMove(Map<String, dynamic> m) {
    if (!hasGame || isOver) return;
    final ply = (m['ply'] as num).toInt();
    if (ply != moves.length + 1) {
      if (ply <= moves.length) return; // duplicate
      _requestSync();
      return;
    }
    final move = dc.NormalMove.fromUci(m['uci'] as String);
    if (!livePosition.isLegal(move) || livePosition.turn == myColor) {
      _requestSync();
      return;
    }
    final mover = livePosition.turn;
    if (m['wMs'] != null) _whiteMs = (m['wMs'] as num).toInt();
    if (m['bMs'] != null) _blackMs = (m['bMs'] as num).toInt();
    _pushMove(move,
        clockMs: info!.unlimited ? null : math.max(0, _msOf(mover)));
    drawOfferedByMe = false; // their move declines my pending offer
    _afterMove();
    _runPremove();
  }

  void _requestSync() {
    if (isHost) {
      _sendSync();
    } else {
      link.send({'t': 'sync_req'});
    }
  }

  void _pushMove(dc.NormalMove move, {bool silent = false, int? clockMs}) {
    final before = livePosition;
    final (after, san) = before.makeSan(move);
    final captured = before.board.occupied.size > after.board.occupied.size;
    moves.add(move);
    sans.add(san);
    positions.add(after);
    displayMoves.add(_displayMove(before, move));
    _repetitionKeys.add(_repKey(after));
    moveClocks.add(clockMs);
    if (!silent) {
      NativeBridge.instance.play(captured ? 'capture' : 'move');
      _saveRecord();
    }
  }

  /// Castling is stored as "king takes own rook"; show it as the king's
  /// destination square like lichess / chess.com.
  cg.Move _displayMove(dc.Position pos, dc.NormalMove move) {
    final piece = pos.board.pieceAt(move.from);
    final target = pos.board.pieceAt(move.to);
    if (piece?.role == dc.Role.king &&
        target?.role == dc.Role.rook &&
        target?.color == piece?.color) {
      final file = move.to.file > move.from.file ? 6 : 2;
      final to = dc.Square(file + move.from.rank * 8);
      return cg.Move(from: move.from.name, to: to.name);
    }
    return cg.Move(
      from: move.from.name,
      to: move.to.name,
      promotion: move.promotion == null
          ? null
          : cg.Role.values.byName(move.promotion!.name),
    );
  }

  void _afterMove() {
    viewIndex = null;
    _checkBoardOutcome();
    if (result == null && !info!.unlimited && moves.length >= 2) {
      clockRunning = livePosition.turn;
      _turnWatch
        ..reset()
        ..start();
    }
    notifyListeners();
  }

  static String _repKey(dc.Position p) => p.fen.split(' ').take(4).join(' ');

  void _checkBoardOutcome({bool silent = false}) {
    final pos = livePosition;
    GameResult? r;
    if (pos.isCheckmate) {
      r = GameResult(pos.turn.opposite, EndReason.checkmate);
    } else if (pos.isStalemate) {
      r = const GameResult(null, EndReason.stalemate);
    } else if (pos.isInsufficientMaterial) {
      r = const GameResult(null, EndReason.insufficientMaterial);
    } else if (_repetitionKeys.where((k) => k == _repetitionKeys.last).length >=
        3) {
      r = const GameResult(null, EndReason.threefold);
    } else if (pos.halfmoves >= 100) {
      r = const GameResult(null, EndReason.fiftyMoves);
    }
    if (r != null) _finish(r, send: false, silent: silent);
  }

  // ===========================================================================
  // Clocks
  // ===========================================================================

  int _msOf(dc.Side s) => s == dc.Side.white ? _whiteMs : _blackMs;

  int _remaining(dc.Side s) {
    final base = s == dc.Side.white ? _whiteMs : _blackMs;
    return clockRunning == s ? base - _turnWatch.elapsedMilliseconds : base;
  }

  void _setMs(dc.Side s, int ms) {
    if (s == dc.Side.white) {
      _whiteMs = ms;
    } else {
      _blackMs = ms;
    }
  }

  /// Remaining time for display (never negative).
  int remainingMs(dc.Side s) => math.max(0, _remaining(s));

  void _tick() {
    if (_disposed) return;
    if (clockRunning == null || isOver || !hasGame) return;
    clockTick.value++;
    final side = clockRunning!;
    final left = _remaining(side);
    if (isLocal || side == myColor) {
      if (!_lowTimeWarned.contains(side) &&
          left < 10000 &&
          info!.timeOf(side).baseMs >= 60000) {
        _lowTimeWarned.add(side);
        NativeBridge.instance.play('lowtime');
      }
      if (left <= 0) _flag(side);
    } else if (left <= -2000) {
      // Opponent's flag fell and they did not report it (frozen / offline).
      _flag(side);
    }
  }

  void _flag(dc.Side loser) {
    _setMs(loser, 0);
    final winner = loser.opposite;
    final r = livePosition.hasInsufficientMaterial(winner)
        ? const GameResult(null, EndReason.timeoutVsInsufficient)
        : GameResult(winner, EndReason.timeout);
    _finish(r);
  }

  // ===========================================================================
  // Results, offers
  // ===========================================================================

  void _finish(GameResult r, {bool send = true, bool silent = false}) {
    if (result != null) return;
    // Freeze clocks at their current values.
    if (clockRunning != null) {
      _setMs(clockRunning!, math.max(0, _remaining(clockRunning!)));
    }
    clockRunning = null;
    _turnWatch.stop();
    result = r;
    premoves.clear();
    drawOfferedByMe = drawOfferedByOpponent = false;
    _saveRecord(now: true);
    if (send) link.send({'t': 'result', 'result': r.toJson()});
    if (!silent) NativeBridge.instance.play('notify');
    notifyListeners();
  }

  void _onRemoteResult(GameResult r) {
    if (isHost) {
      if (result == null) {
        _finish(r, send: false);
      } else if (result!.reason != r.reason || result!.winner != r.winner) {
        link.send({'t': 'result', 'result': result!.toJson()});
      }
    } else {
      if (result == null) {
        _finish(r, send: false);
      } else {
        result = r; // the host has the final word
        _saveRecord(now: true);
        notifyListeners();
      }
    }
  }

  /// The side that resigns: me, or in pass and play the side to move.
  dc.Side get resigningSide => isLocal ? livePosition.turn : myColor;

  void resign() {
    if (!hasGame || isOver) return;
    _finish(GameResult(resigningSide.opposite, EndReason.resign));
  }

  void abort() {
    if (!canAbort) return;
    _finish(const GameResult(null, EndReason.aborted));
  }

  void offerDraw() {
    if (!hasGame || isOver || moves.length < 2) return;
    if (isLocal) {
      // Both players are at the board; the screen asked them already.
      _finish(const GameResult(null, EndReason.agreement));
      return;
    }
    if (drawOfferedByOpponent) {
      acceptDraw();
      return;
    }
    if (drawOfferedByMe) return;
    drawOfferedByMe = true;
    link.send({'t': 'draw_offer'});
    notifyListeners();
  }

  void acceptDraw() {
    if (!drawOfferedByOpponent || isOver) return;
    _finish(const GameResult(null, EndReason.agreement));
  }

  void declineDraw() {
    if (!drawOfferedByOpponent) return;
    drawOfferedByOpponent = false;
    link.send({'t': 'draw_decline'});
    notifyListeners();
  }

  void offerRematch() {
    if (!isOver || opponentLeft || rematchByMe) return;
    if (isLocal) {
      startNewGame();
      return;
    }
    rematchByMe = true;
    link.send({'t': 'rematch'});
    _maybeStartRematch();
    notifyListeners();
  }

  void declineRematch() {
    rematchByOpponent = false;
    link.send({'t': 'rematch_decline'});
    notifyListeners();
  }

  void _maybeStartRematch() {
    if (isHost && rematchByMe && rematchByOpponent) startNewGame();
  }

  /// Host only, when the guest has been gone for a while.
  bool get canClaimVictory =>
      isHost &&
      !isOver &&
      hasGame &&
      !connected &&
      disconnectedSince != null &&
      DateTime.now().difference(disconnectedSince!) >
          const Duration(seconds: 30);

  void claimVictory() {
    if (!canClaimVictory) return;
    _finish(moves.length < 2
        ? const GameResult(null, EndReason.aborted)
        : GameResult(myColor, EndReason.opponentLeft));
  }

  /// Leaving the game screen. An unfinished game counts as resigned.
  Future<void> leave() async {
    if (isLocal) {
      // Pass and play: an unfinished game stays in My games as unfinished.
      if (clockRunning != null) {
        _setMs(clockRunning!, math.max(0, _remaining(clockRunning!)));
        clockRunning = null;
      }
      dispose();
      return;
    }
    if (hasGame && !isOver) {
      if (canAbort) {
        abort();
      } else {
        resign();
      }
    }
    link.send({'t': 'leave'});
    await Future<void>.delayed(const Duration(milliseconds: 250));
    dispose();
  }

  // ===========================================================================
  // Viewing history / premoves
  // ===========================================================================

  PremoveMode get premoveMode => AppSettings.instance.premoveMode;

  /// True while moves dropped on the board are queued instead of played.
  bool get inPremoveMode =>
      hasGame &&
      !isOver &&
      isLive &&
      !isMyTurn &&
      connected &&
      premoveMode != PremoveMode.off;

  /// The board with my queued premoves applied (what the player sees).
  dc.Board get premoveBoard {
    var b = livePosition.board;
    for (final m in premoves) {
      b = applyPremove(b, m, livePosition.castles);
    }
    return b;
  }

  /// Squares involved in queued premoves (highlighted on the board).
  Set<String> get premoveSquares => {
        for (final m in premoves) ...[m.from.name, m.to.name],
      };

  /// Queues a move made during the opponent's turn. Returns true if queued.
  bool queuePremove(cg.Move move) {
    if (!inPremoveMode) return false;
    final m = _fromCg(move);
    if (m == null) return false;
    final board = premoveBoard;
    final piece = board.pieceAt(m.from);
    if (piece == null || piece.color != myColor) return false;
    final targets = premoveTargets(board, m.from,
        castles: livePosition.castles, chess960: info!.isChess960Like);
    if (!targets.contains(m.to)) return false;
    if (premoveMode == PremoveMode.single) premoves.clear();
    if (premoves.length >= 30) return false;
    premoves.add(m);
    notifyListeners();
    return true;
  }

  void cancelPremoves() {
    if (premoves.isEmpty) return;
    premoves.clear();
    notifyListeners();
  }

  /// Right after the opponent moved: play the first queued premove if it is
  /// legal now, otherwise drop the whole queue (like chess.com).
  void _runPremove() {
    if (premoves.isEmpty) return;
    if (isOver || !isMyTurn || premoveMode == PremoveMode.off) {
      premoves.clear();
      notifyListeners();
      return;
    }
    final next = resolvePremove(livePosition, premoves.removeAt(0));
    if (next == null) {
      premoves.clear();
      notifyListeners();
      return;
    }
    _playMove(next);
    // Drop the rest if a queued piece is gone (captured): it can never be
    // played, and showing it would be confusing.
    var b = livePosition.board;
    for (final m in premoves) {
      final p = b.pieceAt(m.from);
      if (p == null || p.color != myColor) {
        premoves.clear();
        break;
      }
      b = applyPremove(b, m, livePosition.castles);
    }
    notifyListeners();
  }

  // ===========================================================================
  // Clocks while viewing earlier moves
  // ===========================================================================

  /// What [side]'s clock showed at position [index] (after [index] moves).
  int clockAt(dc.Side side, int index) {
    for (var i = math.min(index, moveClocks.length) - 1; i >= 0; i--) {
      if (positions[i].turn == side && moveClocks[i] != null) {
        return moveClocks[i]!;
      }
    }
    return info!.timeOf(side).baseMs;
  }

  /// The clock to show: live, or as it was at the move being viewed.
  int displayMs(dc.Side side) =>
      isLive ? remainingMs(side) : clockAt(side, viewIndex!);

  // ===========================================================================
  // Take back (pass and play only)
  // ===========================================================================

  bool get canTakeBack => isLocal && hasGame && !isOver && moves.isNotEmpty;

  /// Undoes the last move; the mover gets back the time they had before it.
  void takeBack() {
    if (!canTakeBack) return;
    final ucis = [for (final m in moves.take(moves.length - 1)) m.uci];
    _loadGame(info!, moveUcis: ucis);
    final n = moves.length;
    _whiteMs = clockAt(dc.Side.white, n);
    _blackMs = clockAt(dc.Side.black, n);
    if (!info!.unlimited && n >= 2) {
      clockRunning = livePosition.turn;
      _turnWatch
        ..reset()
        ..start();
    }
    if (moves.isEmpty && _record != null) {
      // Back to the start: nothing worth keeping in My games.
      _saveTimer?.cancel();
      GameStore.instance.delete([_record!.id]);
      _record = null;
    } else {
      _saveRecord();
    }
    notifyListeners();
  }

  void viewPly(int? index) {
    if (!hasGame) return;
    if (index != null) {
      index = index.clamp(0, positions.length - 1);
      if (index == positions.length - 1) index = null;
    }
    viewIndex = index;
    notifyListeners();
  }

  void stepBack() => viewPly((viewIndex ?? positions.length - 1) - 1);
  void stepForward() {
    if (viewIndex != null) viewPly(viewIndex! + 1);
  }

  /// Valid moves for the board: legal moves on my turn, possible premoves
  /// (on the premove board) during the opponent's turn.
  cg.ValidMoves get validMoves {
    if (inPremoveMode) {
      final board = premoveBoard;
      final out = <String, ISet<String>>{};
      for (final sq in board.bySide(myColor).squares) {
        final t = premoveTargets(board, sq,
            castles: livePosition.castles, chess960: info!.isChess960Like);
        if (t.isNotEmpty) out[sq.name] = ISet({for (final d in t) d.name});
      }
      return IMap(out);
    }
    if (!hasGame || isOver || !isLive || !isMyTurn) return const IMap.empty();
    final map = dc.makeLegalMoves(livePosition);
    return IMap({
      for (final e in map.entries)
        e.key.name: ISet({for (final s in e.value) s.name}),
    });
  }

  /// Last move to highlight for the shown position.
  cg.Move? get shownLastMove {
    final idx = viewIndex ?? positions.length - 1;
    return idx == 0 ? null : displayMoves[idx - 1];
  }

  // ===========================================================================
  // Network events
  // ===========================================================================

  void _onConnectionChanged() {
    if (connected) {
      disconnectedSince = null;
    } else {
      disconnectedSince = DateTime.now();
      premoves.clear();
    }
    notifyListeners();
  }

  void _onMessage(Map<String, dynamic> m) {
    if (_disposed) return;
    switch (m['t']) {
      case 'start':
        opponentName = m['hostName'] as String? ?? opponentName;
        opponentLeft = false;
        _loadGame(GameInfo.fromJson(m['game'] as Map<String, dynamic>));
        NativeBridge.instance.play('notify');
      case 'sync':
        _applySync(m);
      case 'sync_req':
        if (isHost) _sendSync();
      case 'move':
        _onRemoteMove(m);
      case 'result':
        _onRemoteResult(
            GameResult.fromJson(m['result'] as Map<String, dynamic>));
      case 'draw_offer':
        if (!isOver) {
          drawOfferedByOpponent = true;
          if (drawOfferedByMe) {
            // Both offered at the same time.
            _finish(const GameResult(null, EndReason.agreement));
          }
          notifyListeners();
        }
      case 'draw_decline':
        if (drawOfferedByMe) {
          drawOfferedByMe = false;
          toast.value = 'Draw offer declined';
          notifyListeners();
        }
      case 'rematch':
        rematchByOpponent = true;
        _maybeStartRematch();
        notifyListeners();
      case 'rematch_decline':
        if (rematchByMe) {
          rematchByMe = false;
          toast.value = 'Rematch declined';
          notifyListeners();
        }
      case 'leave':
        opponentLeft = true;
        if (hasGame && !isOver) {
          _finish(
              moves.length < 2
                  ? const GameResult(null, EndReason.aborted)
                  : GameResult(myColor, EndReason.opponentLeft),
              send: false);
        }
        rematchByOpponent = false;
        notifyListeners();
    }
  }

  // ===========================================================================
  // Saving to "My games"
  // ===========================================================================

  /// Saves the current game soon (or [now]). Aborted games and games without
  /// moves are not kept.
  void _saveRecord({bool now = false}) {
    if (!hasGame) return;
    if (result?.reason == EndReason.aborted || moves.isEmpty) {
      _saveTimer?.cancel();
      final r = _record;
      if (r != null && result?.reason == EndReason.aborted) {
        _record = null;
        GameStore.instance.delete([r.id]);
      }
      return;
    }
    _saveTimer?.cancel();
    if (now) {
      _writeRecord();
    } else {
      _saveTimer = Timer(const Duration(seconds: 2), _writeRecord);
    }
  }

  void _flushSave() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      _writeRecord();
    }
  }

  void _writeRecord() {
    final i = info;
    if (i == null || moves.isEmpty) return;
    final white = myColor == dc.Side.white ? myName : opponentName;
    final black = myColor == dc.Side.white ? opponentName : myName;
    final r = _record ??= GameRecord(
      id: GameStore.newId(),
      date: DateTime.now(),
      white: white,
      black: black,
      startFen: i.startFen,
      moves: [],
      clocks: [],
      myColor: isLocal ? null : myColor,
      variant: i.variant,
      label: i.label,
      oddsText: i.oddsText,
      whiteTime: i.whiteTime,
      blackTime: i.blackTime,
    );
    r
      ..white = white
      ..black = black
      ..result = result == null ? '*' : GameRecord.pgnResultOf(result!)
      ..endReason = result?.reason
      ..resultText = result?.detail;
    r.moves
      ..clear()
      ..addAll(moves.map((m) => m.uci));
    r.clocks
      ..clear()
      ..addAll(moveClocks);
    GameStore.instance.save(r);
  }

  /// The saved record of the current game (after at least one move).
  GameRecord? get record => _record;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _flushSave();
    _ticker?.cancel();
    _sub?.cancel();
    link.connected.removeListener(_onConnectionChanged);
    link.dispose();
    super.dispose();
  }
}
