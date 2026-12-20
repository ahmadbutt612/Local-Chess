import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';

import 'models.dart';
import 'net/connection.dart';
import 'net/host.dart';
import 'platform.dart';

/// Owns one network session (possibly several games via rematch).
///
/// Both players compute board outcomes (mate, stalemate, repetitionâ€¦) on their
/// own. Events that cannot be derived from the moves (resign, time-out, draw
/// agreement, abort) are sent as a 'result'; the host is the tie-breaker.
class GameController extends ChangeNotifier {
  GameController.host({
    required HostLink this.hostLink,
    required GameSetup this.setup,
    required this.myName,
  })  : isHost = true,
        link = hostLink {
    _init();
    hostLink!.joins.listen(_onGuestJoin);
  }

  GameController.guest({required this.link, required this.myName})
      : isHost = false,
        hostLink = null,
        setup = null {
    _init();
  }

  final bool isHost;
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
  GameResult? result;

  // ---- clocks ----
  int _whiteMs = 0;
  int _blackMs = 0;
  dc.Side? clockRunning;
  final Stopwatch _turnWatch = Stopwatch();
  Timer? _ticker;
  bool _lowTimeWarned = false;

  /// Lightweight notifier so only the clocks repaint every 100 ms.
  final ValueNotifier<int> clockTick = ValueNotifier(0);

  // ---- offers / status ----
  bool drawOfferedByMe = false;
  bool drawOfferedByOpponent = false;
  bool rematchByMe = false;
  bool rematchByOpponent = false;
  bool opponentLeft = false;
  DateTime? disconnectedSince;

  /// Short-lived message for a snackbar ("Draw offer declined" â€¦).
  final ValueNotifier<String?> toast = ValueNotifier(null);

  /// Index into [positions] being viewed, or null for the live position.
  int? viewIndex;
  cg.Move? premove;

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
  bool get isMyTurn => hasGame && livePosition.turn == myColor;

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
    premove = null;
    _lowTimeWarned = false;
    _whiteMs = game.whiteTime.baseMs;
    _blackMs = game.blackTime.baseMs;
    clockRunning = null;
    _turnWatch
      ..stop()
      ..reset();
    for (final uci in moveUcis) {
      final m = dc.NormalMove.fromUci(uci);
      if (!livePosition.isLegal(m)) break;
      _pushMove(m, silent: true);
    }
    if (whiteMs != null) _whiteMs = whiteMs;
    if (blackMs != null) _blackMs = blackMs;
    if (gameResult != null) {
      result = gameResult;
      clockRunning = null;
      _turnWatch.stop();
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

  /// Called by the board. Returns true if the move was played.
  bool playUserMove(cg.Move move) {
    if (!hasGame || isOver || !isLive || !isMyTurn || !connected) return false;
    final from = dc.Square.parse(move.from);
    final to = dc.Square.parse(move.to);
    if (from == null || to == null) return false;
    final dc.NormalMove raw = dc.NormalMove(
      from: from,
      to: to,
      promotion: move.promotion == null
          ? null
          : dc.Role.values.byName(move.promotion!.name),
    );
    final normalized = livePosition.normalizeMove(raw) as dc.NormalMove;
    if (!livePosition.isLegal(normalized)) return false;

    final mover = livePosition.turn;
    final clockWasRunning = moves.length >= 2 && !info!.unlimited;
    if (clockWasRunning) {
      final tc = info!.timeOf(mover);
      final left = _remaining(mover) + tc.incMs;
      _setMs(mover, left);
    }
    _pushMove(normalized);
    drawOfferedByOpponent = false; // moving declines a pending offer
    link.send({
      't': 'move',
      'uci': normalized.uci,
      'ply': moves.length,
      'wMs': _whiteMs,
      'bMs': _blackMs,
    });
    _afterMove();
    return true;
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
    _pushMove(move);
    if (m['wMs'] != null) _whiteMs = (m['wMs'] as num).toInt();
    if (m['bMs'] != null) _blackMs = (m['bMs'] as num).toInt();
    drawOfferedByMe = false; // their move declines my pending offer
    _afterMove();
  }

  void _requestSync() {
    if (isHost) {
      _sendSync();
    } else {
      link.send({'t': 'sync_req'});
    }
  }

  void _pushMove(dc.NormalMove move, {bool silent = false}) {
    final before = livePosition;
    final (after, san) = before.makeSan(move);
    final captured = before.board.occupied.size > after.board.occupied.size;
    moves.add(move);
    sans.add(san);
    positions.add(after);
    displayMoves.add(_displayMove(before, move));
    _repetitionKeys.add(_repKey(after));
    if (!silent) {
      NativeBridge.instance.play(captured ? 'capture' : 'move');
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
    if (side == myColor) {
      if (!_lowTimeWarned &&
          left < 10000 &&
          info!.timeOf(side).baseMs >= 60000) {
        _lowTimeWarned = true;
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
    premove = null;
    drawOfferedByMe = drawOfferedByOpponent = false;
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
        notifyListeners();
      }
    }
  }

  void resign() {
    if (!hasGame || isOver) return;
    _finish(GameResult(myColor.opposite, EndReason.resign));
  }

  void abort() {
    if (!canAbort) return;
    _finish(const GameResult(null, EndReason.aborted));
  }

  void offerDraw() {
    if (!hasGame || isOver || moves.length < 2) return;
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

  void setPremove(cg.Move? m) {
    premove = m;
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

  /// Valid moves for the board: only for the live position on my turn.
  cg.ValidMoves get validMoves {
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
      premove = null;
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

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ticker?.cancel();
    _sub?.cancel();
    link.connected.removeListener(_onConnectionChanged);
    link.dispose();
    super.dispose();
  }
}
