import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess_clock.dart';
import '../models.dart';
import '../platform.dart';
import '../settings.dart';
import 'host_setup_screen.dart' show TimeEditor, TimeTile, kTimePresets;
import 'theme.dart';
import 'widgets.dart' show formatClock;

/// A chess clock for over-the-board games. The phone lies between the
/// players: the top half is turned towards the player opposite.
class ChessClockScreen extends StatefulWidget {
  const ChessClockScreen({super.key});
  @override
  State<ChessClockScreen> createState() => _ChessClockScreenState();
}

class _ChessClockScreenState extends State<ChessClockScreen> {
  late final ChessClock _clock;
  Timer? _ticker;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _clock = ChessClock(
        ChessClockConfig.fromJson(AppSettings.instance.chessClock));
    _clock.addListener(_changed);
    _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
    NativeBridge.instance.keepScreenOn(true);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _clock.removeListener(_changed);
    _clock.dispose();
    _focus.dispose();
    NativeBridge.instance.keepScreenOn(false);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _tick() {
    if (_clock.running == null || _clock.paused) return;
    switch (_clock.tick()) {
      case ClockEvent.lowTime:
        NativeBridge.instance.play('lowtime');
      case ClockEvent.flag:
        NativeBridge.instance.play('notify');
        HapticFeedback.heavyImpact();
      case ClockEvent.none:
        break;
    }
    if (mounted) setState(() {});
  }

  void _press(int p) {
    if (_clock.press(p)) {
      NativeBridge.instance.play('move');
      HapticFeedback.lightImpact();
    }
  }

  bool get _inProgress => _clock.started && !_clock.finished;

  Future<bool> _confirm(String title, String body, String ok) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
        ],
      ),
    );
    return r ?? false;
  }

  Future<void> _reset() async {
    if (_inProgress) {
      _clock.pause();
      if (!await _confirm('Reset the clock?',
          'Both clocks go back to the start.', 'Reset')) {
        return;
      }
    }
    _clock.reset();
  }

  Future<void> _openSettings() async {
    _clock.pause();
    if (_inProgress &&
        !await _confirm('Change the time?',
            'This resets the clock for a new game.', 'Continue')) {
      return;
    }
    if (!mounted) return;
    final cfg = await Navigator.push<ChessClockConfig>(
      context,
      MaterialPageRoute(
          builder: (_) => _ClockSetupScreen(initial: _clock.config.copy())),
    );
    if (cfg == null) return;
    AppSettings.instance.chessClock = cfg.toJson();
    AppSettings.instance.save();
    _clock.reset(cfg);
  }

  Future<void> _adjust(int p) async {
    if (_clock.finished) return;
    _clock.pause();
    final delta = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  'Adjust ${p == 0 ? 'top' : 'bottom'} clock (${formatClock(_clock.remaining(p))})',
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textBright)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in const [-60, -10, 10, 60, 120])
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, s * 1000),
                      child: Text(s < 0
                          ? '− ${s.abs() >= 60 ? '${s.abs() ~/ 60} min' : '${s.abs()} s'}'
                          : '+ ${s >= 60 ? '${s ~/ 60} min' : '$s s'}'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (delta != null) _clock.adjust(p, delta);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.space:
      case LogicalKeyboardKey.enter:
        // Ends the turn of whoever is running (or starts the clock).
        if (_clock.paused) {
          _clock.resume();
        } else {
          _press(_clock.running ?? 0);
        }
      case LogicalKeyboardKey.keyP:
        _clock.paused ? _clock.resume() : _clock.pause();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_inProgress,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        _clock.pause();
        if (await _confirm('Leave the clock?', 'The clock will be reset.',
                'Leave') &&
            context.mounted) {
          Navigator.of(context).pop();
          return;
        }
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: LayoutBuilder(builder: (context, box) {
              final landscape = box.maxWidth > box.maxHeight;
              final top = _Panel(
                clock: _clock,
                player: 0,
                onPress: () => _press(0),
                onLongPress: () => _adjust(0),
              );
              final bottom = _Panel(
                clock: _clock,
                player: 1,
                onPress: () => _press(1),
                onLongPress: () => _adjust(1),
              );
              final bar = _controls(vertical: landscape);
              if (landscape) {
                return Row(children: [
                  Expanded(child: top),
                  bar,
                  Expanded(child: bottom),
                ]);
              }
              return Column(children: [
                Expanded(child: RotatedBox(quarterTurns: 2, child: top)),
                bar,
                Expanded(child: bottom),
              ]);
            }),
          ),
        ),
      ),
    );
  }

  Widget _controls({required bool vertical}) {
    final running = _clock.running != null && !_clock.paused;
    Widget btn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
          tooltip: tip,
          iconSize: 30,
          color: AppColors.textBright,
          disabledColor: AppColors.border,
          icon: Icon(icon),
          onPressed: onTap,
        );
    final children = [
      btn(Icons.arrow_back, 'Back', () => Navigator.maybePop(context)),
      btn(running ? Icons.pause_rounded : Icons.play_arrow_rounded,
          running ? 'Pause (P)' : 'Resume (P)',
          running
              ? _clock.pause
              : (_clock.paused ? _clock.resume : null)),
      btn(Icons.restart_alt, 'Reset', _clock.started ? _reset : null),
      btn(Icons.tune, 'Time settings', _openSettings),
      btn(
          AppSettings.instance.sounds
              ? Icons.volume_up_outlined
              : Icons.volume_off_outlined,
          'Sound', () {
        AppSettings.instance.sounds = !AppSettings.instance.sounds;
        AppSettings.instance.save();
        setState(() {});
      }),
    ];
    final label = Text(
      _clock.config.label,
      textAlign: TextAlign.center,
      style: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
    );
    if (vertical) {
      return SizedBox(
        width: 76,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: children,
        ),
      );
    }
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: children,
          ),
          label,
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.clock,
    required this.player,
    required this.onPress,
    required this.onLongPress,
  });

  final ChessClock clock;
  final int player;
  final VoidCallback onPress;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final ms = clock.remaining(player);
    final active = clock.running == player;
    final flagged = clock.flagged == player;
    final low = ms < 10000;
    final Color bg;
    final Color fg;
    if (flagged) {
      bg = const Color(0xffb33430);
      fg = Colors.white;
    } else if (active && clock.paused) {
      bg = const Color(0xff4a5d3a);
      fg = Colors.white70;
    } else if (active) {
      bg = low ? const Color(0xffd0453f) : AppColors.green;
      fg = Colors.white;
    } else {
      bg = AppColors.surfaceHigh;
      fg = clock.finished ? AppColors.textDim : AppColors.textBright;
    }
    final delay = clock.delayLeft(player);
    String? note;
    if (flagged) {
      note = 'Time is up';
    } else if (!clock.started) {
      note = 'Tap to start your opponent\'s clock';
    } else if (active && clock.paused) {
      note = 'Paused';
    } else if (delay > 0) {
      note = 'Delay ${(delay / 1000).toStringAsFixed(1)} s';
    }
    final side = clock.white == null
        ? null
        : (clock.white == player ? 'White' : 'Black');
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // React on touch-down: a chess clock must feel instant.
          onTapDown: (_) => onPress(),
          onLongPress: onLongPress,
          child: Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatClock(ms),
                      style: TextStyle(
                        color: fg,
                        fontSize: 110,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 14,
                top: 10,
                child: Text(
                  [
                    ?side,
                    'Moves: ${clock.moves[player]}',
                  ].join('  •  '),
                  style: TextStyle(color: fg.withAlpha(200), fontSize: 15),
                ),
              ),
              if (note != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: Text(
                    note,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: fg.withAlpha(220),
                        fontSize: 15,
                        fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Time settings
// ---------------------------------------------------------------------------

class _ClockSetupScreen extends StatefulWidget {
  const _ClockSetupScreen({required this.initial});
  final ChessClockConfig initial;
  @override
  State<_ClockSetupScreen> createState() => _ClockSetupScreenState();
}

class _ClockSetupScreenState extends State<_ClockSetupScreen> {
  late final ChessClockConfig _c = widget.initial;
  late bool _custom = _c.hasOdds ||
      _c.mode != ClockMode.increment ||
      !_presets.contains(_c.bottom);

  static final _presets =
      kTimePresets.where((t) => !t.unlimited).toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final extraLabel =
        _c.mode == ClockMode.increment ? 'Increment' : 'Delay';
    return Scaffold(
      appBar: AppBar(title: const Text('Clock settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              const SectionTitle('Time control'),
              LayoutBuilder(builder: (context, box) {
                final cols = box.maxWidth > 460 ? 4 : 3;
                final w = (box.maxWidth - (cols - 1) * 8) / cols;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in _presets)
                      TimeTile(
                        width: w,
                        title: p.label,
                        subtitle: p.category,
                        selected: !_custom && _c.bottom == p,
                        onTap: () => setState(() {
                          _custom = false;
                          _c
                            ..top = p
                            ..bottom = p
                            ..mode = ClockMode.increment;
                        }),
                      ),
                    TimeTile(
                      width: w,
                      title: 'Custom',
                      subtitle: 'Any time',
                      selected: _custom,
                      onTap: () => setState(() => _custom = true),
                    ),
                  ],
                );
              }),
              if (_custom) ...[
                const SizedBox(height: 14),
                SegmentedButton<ClockMode>(
                  showSelectedIcon: false,
                  segments: [
                    for (final m in ClockMode.values)
                      ButtonSegment(value: m, label: Text(m.label)),
                  ],
                  selected: {_c.mode},
                  onSelectionChanged: (v) =>
                      setState(() => _c.mode = v.first),
                ),
                const SizedBox(height: 6),
                Text(_c.mode.help,
                    style: const TextStyle(
                        color: AppColors.textDim, fontSize: 13)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Time odds',
                      style: TextStyle(color: AppColors.textBright)),
                  subtitle: const Text('Give each player a different time'),
                  value: _c.hasOdds,
                  onChanged: (v) => setState(() {
                    _c.top = v
                        ? TimeControl(
                            (_c.bottom.baseMs ~/ 2).clamp(15000, 1 << 31),
                            _c.bottom.incMs)
                        : _c.bottom;
                  }),
                ),
                if (_c.hasOdds) ...[
                  TimeEditor(
                    title: 'Top player',
                    incrementLabel: extraLabel,
                    value: _c.top,
                    onChanged: (t) => setState(() => _c.top = t),
                  ),
                  const SizedBox(height: 8),
                  TimeEditor(
                    title: 'Bottom player',
                    incrementLabel: extraLabel,
                    value: _c.bottom,
                    onChanged: (t) => setState(() => _c.bottom = t),
                  ),
                ] else
                  TimeEditor(
                    title: 'Both players',
                    incrementLabel: extraLabel,
                    value: _c.bottom,
                    onChanged: (t) => setState(() {
                      _c.top = t;
                      _c.bottom = t;
                    }),
                  ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Extra time after a number of moves',
                      style: TextStyle(color: AppColors.textBright)),
                  subtitle: const Text(
                      'Tournament style, e.g. 30 more minutes after move 40.'),
                  value: _c.stageMoves > 0,
                  onChanged: (v) => setState(() {
                    _c.stageMoves = v ? 40 : 0;
                    _c.stageBonusMs = v ? 30 * 60000 : 0;
                  }),
                ),
                if (_c.stageMoves > 0) ...[
                  Text('After move ${_c.stageMoves}',
                      style: const TextStyle(color: AppColors.textDim)),
                  Slider(
                    value: _c.stageMoves.toDouble(),
                    min: 10,
                    max: 80,
                    divisions: 14,
                    onChanged: (v) =>
                        setState(() => _c.stageMoves = v.round()),
                  ),
                  Text('Add ${_c.stageBonusMs ~/ 60000} minutes',
                      style: const TextStyle(color: AppColors.textDim)),
                  Slider(
                    value: (_c.stageBonusMs ~/ 60000).toDouble(),
                    min: 5,
                    max: 60,
                    divisions: 11,
                    onChanged: (v) => setState(
                        () => _c.stageBonusMs = v.round() * 60000),
                  ),
                ],
              ],
              const SizedBox(height: 24),
              PrimaryButton(
                label: 'Use this time',
                icon: Icons.check,
                onPressed: () => Navigator.pop(context, _c),
              ),
              const SizedBox(height: 16),
              const Text(
                'How to use: put the device between the players. The player with Black taps first to start White\'s clock, then each player taps their own side after moving. Long-press a clock to add or remove time.',
                style: TextStyle(color: AppColors.textDim, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
