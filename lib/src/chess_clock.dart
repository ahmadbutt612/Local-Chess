import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'models.dart';

/// How the extra seconds of a time control are given.
enum ClockMode {
  /// Fischer: the seconds are added after each move.
  increment('Increment', 'Seconds are added after each move.'),

  /// Simple (US) delay: the clock waits that long before it starts counting
  /// down each turn.
  delay('Delay', 'Each turn, the clock waits before counting down.'),

  /// Bronstein: after each move you get back the time you used, up to the
  /// delay.
  bronstein('Bronstein',
      'After each move you get back the time you used, up to the delay.');

  const ClockMode(this.label, this.help);
  final String label;
  final String help;
}

/// Settings of the over-the-board chess clock. Player 0 sits at the top of
/// the screen, player 1 at the bottom.
class ChessClockConfig {
  ChessClockConfig({
    this.top = const TimeControl(300000, 3000),
    this.bottom = const TimeControl(300000, 3000),
    this.mode = ClockMode.increment,
    this.stageMoves = 0,
    this.stageBonusMs = 0,
  });

  /// Time controls; [TimeControl.incMs] is the increment or the delay.
  TimeControl top;
  TimeControl bottom;
  ClockMode mode;

  /// Tournament-style extra time: after a player's [stageMoves]-th move they
  /// get [stageBonusMs] more (0 = off).
  int stageMoves;
  int stageBonusMs;

  bool get hasOdds => top != bottom;
  TimeControl of(int player) => player == 0 ? top : bottom;

  String get label {
    String one(TimeControl t) {
      final extra = t.incMs ~/ 1000;
      final base = formatMinutes(t.baseMs);
      return switch (mode) {
        ClockMode.increment => '$base+$extra',
        ClockMode.delay => '$base d$extra',
        ClockMode.bronstein => '$base b$extra',
      };
    }

    final s = hasOdds ? '${one(top)} vs ${one(bottom)}' : one(bottom);
    if (stageMoves > 0 && stageBonusMs > 0) {
      return '$s, +${formatMinutes(stageBonusMs)} after move $stageMoves';
    }
    return s;
  }

  ChessClockConfig copy() => ChessClockConfig.fromJson(toJson());

  Map<String, dynamic> toJson() => {
        'top': top.toJson(),
        'bottom': bottom.toJson(),
        'mode': mode.name,
        'stageMoves': stageMoves,
        'stageBonus': stageBonusMs,
      };

  static ChessClockConfig fromJson(Map<String, dynamic>? j) {
    if (j == null) return ChessClockConfig();
    try {
      TimeControl tc(Object? v) {
        final t = TimeControl.fromJson(v as Map<String, dynamic>);
        return t.unlimited ? const TimeControl(300000, 0) : t;
      }

      return ChessClockConfig(
        top: tc(j['top']),
        bottom: tc(j['bottom']),
        mode: ClockMode.values.asNameMap()[j['mode']] ?? ClockMode.increment,
        stageMoves: (j['stageMoves'] as num?)?.toInt() ?? 0,
        stageBonusMs: (j['stageBonus'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return ChessClockConfig();
    }
  }
}

/// What happened during a [ChessClock.tick].
enum ClockEvent { none, lowTime, flag }

/// A two-player chess clock. Pressing your side ends your turn and starts the
/// opponent's time, like a real clock.
class ChessClock extends ChangeNotifier {
  ChessClock(this.config, {int Function()? now})
      : _now = now ?? _defaultNow {
    reset();
  }

  static final Stopwatch _sw = Stopwatch()..start();
  static int _defaultNow() => _sw.elapsedMilliseconds;

  final int Function() _now;
  ChessClockConfig config;

  final List<int> _ms = [0, 0];
  final List<int> moves = [0, 0];
  final Set<int> _lowWarned = {};

  /// Whose time is running (also while paused); null before the start and
  /// after a flag.
  int? running;
  bool paused = false;

  /// The player whose time ran out.
  int? flagged;

  /// The player who plays White: the one whose clock started first.
  int? white;

  int _elapsedBefore = 0;
  int? _since;

  bool get started => white != null;
  bool get finished => flagged != null;

  int get _elapsed =>
      _elapsedBefore + (_since == null ? 0 : _now() - _since!);

  void reset([ChessClockConfig? newConfig]) {
    if (newConfig != null) config = newConfig;
    _ms[0] = config.top.baseMs;
    _ms[1] = config.bottom.baseMs;
    moves[0] = moves[1] = 0;
    _lowWarned.clear();
    running = null;
    paused = false;
    flagged = null;
    white = null;
    _elapsedBefore = 0;
    _since = null;
    notifyListeners();
  }

  int _delayOf(int p) => config.of(p).incMs;

  /// Time left for [p] right now.
  int remaining(int p) {
    if (running != p) return math.max(0, _ms[p]);
    final el = _elapsed;
    final used = config.mode == ClockMode.delay
        ? math.max(0, el - _delayOf(p))
        : el;
    return math.max(0, _ms[p] - used);
  }

  /// Delay still to wait this turn (simple delay mode only).
  int delayLeft(int p) {
    if (config.mode != ClockMode.delay || running != p) return 0;
    return math.max(0, _delayOf(p) - _elapsed);
  }

  void _startTurn(int p) {
    running = p;
    _elapsedBefore = 0;
    _since = _now();
  }

  /// Player [p] taps their side. Returns true if it changed anything.
  bool press(int p) {
    if (finished || paused) return false;
    if (running == null) {
      // The first tap starts the opponent's clock; they play White.
      white = 1 - p;
      _startTurn(1 - p);
      notifyListeners();
      return true;
    }
    if (running != p) return false;
    final el = _elapsed;
    final extra = _delayOf(p);
    switch (config.mode) {
      case ClockMode.increment:
        _ms[p] = _ms[p] - el + extra;
      case ClockMode.delay:
        _ms[p] = _ms[p] - math.max(0, el - extra);
      case ClockMode.bronstein:
        _ms[p] = _ms[p] - el + math.min(el, extra);
    }
    if (_ms[p] <= 0) {
      _flag(p);
      return true;
    }
    moves[p]++;
    if (config.stageMoves > 0 &&
        config.stageBonusMs > 0 &&
        moves[p] == config.stageMoves) {
      _ms[p] += config.stageBonusMs;
    }
    if (_ms[p] >= 10000) _lowWarned.remove(p);
    _startTurn(1 - p);
    notifyListeners();
    return true;
  }

  void pause() {
    if (running == null || paused || finished) return;
    _elapsedBefore = _elapsed;
    _since = null;
    paused = true;
    notifyListeners();
  }

  void resume() {
    if (!paused) return;
    paused = false;
    _since = _now();
    notifyListeners();
  }

  /// Adds (or with a negative value removes) time, e.g. for a penalty.
  void adjust(int p, int deltaMs) {
    if (finished) return;
    _ms[p] = math.max(1000, _ms[p] + deltaMs);
    if (_ms[p] >= 10000) _lowWarned.remove(p);
    notifyListeners();
  }

  void _flag(int p) {
    _ms[p] = 0;
    flagged = p;
    running = null;
    paused = false;
    _since = null;
    notifyListeners();
  }

  /// Call often (every ~50 ms) while the clock is shown.
  ClockEvent tick() {
    final p = running;
    if (p == null || paused) return ClockEvent.none;
    final left = remaining(p);
    if (left <= 0 && delayLeft(p) == 0) {
      _flag(p);
      return ClockEvent.flag;
    }
    if (left < 10000 &&
        config.of(p).baseMs >= 60000 &&
        !_lowWarned.contains(p)) {
      _lowWarned.add(p);
      return ClockEvent.lowTime;
    }
    return ClockEvent.none;
  }
}
