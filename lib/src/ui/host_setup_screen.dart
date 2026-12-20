import 'dart:math';

import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

import '../models.dart';
import '../settings.dart';
import '../game_controller.dart';
import 'board_editor.dart';
import 'game_screen.dart';
import 'lobby_screen.dart';
import 'theme.dart';
import 'widgets.dart';

const kTimePresets = <TimeControl>[
  TimeControl(60000, 0),
  TimeControl(120000, 1000),
  TimeControl(180000, 0),
  TimeControl(180000, 2000),
  TimeControl(300000, 0),
  TimeControl(300000, 3000),
  TimeControl(600000, 0),
  TimeControl(600000, 5000),
  TimeControl(900000, 10000),
  TimeControl(1800000, 0),
  TimeControl(1800000, 20000),
  TimeControl.unlimited(),
];

// Same steps lichess uses for its sliders.
const _minuteSteps = <double>[
  0, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, //
  15, 16, 17, 18, 19, 20, 25, 30, 35, 40, 45, 60, 75, 90, 105, 120, 150, 180,
];
const _incSteps = <int>[
  0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, //
  25, 30, 35, 40, 45, 60, 90, 120, 150, 180,
];

class HostSetupScreen extends StatefulWidget {
  const HostSetupScreen({super.key, this.local = false});

  /// Pass and play on this device instead of hosting a network game.
  final bool local;
  @override
  State<HostSetupScreen> createState() => _HostSetupScreenState();
}

class _HostSetupScreenState extends State<HostSetupScreen> {
  late GameSetup _setup;
  bool _custom = false;
  final _id960 = TextEditingController();
  final _whiteName = TextEditingController();
  final _blackName = TextEditingController();

  bool get _local => widget.local;

  @override
  void initState() {
    super.initState();
    final s = AppSettings.instance;
    _setup = GameSetup.fromJson(
        (_local ? s.lastLocalSetup : s.lastSetup).toJson());
    if (_local) _setup.colorChoice = ColorChoice.white;
    _whiteName.text =
        s.passWhiteName.isNotEmpty ? s.passWhiteName : s.playerName;
    _blackName.text =
        s.passBlackName.isNotEmpty ? s.passBlackName : 'Player 2';
    _custom = _setup.hasTimeOdds ||
        (!kTimePresets.contains(_setup.hostTime));
    _id960.text = '${_setup.chess960Id}';
  }

  @override
  void dispose() {
    _id960.dispose();
    _whiteName.dispose();
    _blackName.dispose();
    super.dispose();
  }

  String get _previewFen => switch (_setup.variant) {
        Variant.standard => kStandardFen,
        Variant.chess960 => _setup.random960
            ? chess960Fen(518)
            : chess960Fen(_setup.chess960Id.clamp(0, 959)),
        Variant.custom => _setup.customFen,
      };

  void _create() {
    if (_local) {
      final s = AppSettings.instance;
      String name(TextEditingController t, String fallback) =>
          t.text.trim().isEmpty ? fallback : t.text.trim();
      s.lastLocalSetup = _setup;
      s.passWhiteName = name(_whiteName, 'White');
      s.passBlackName = name(_blackName, 'Black');
      s.save();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => GameScreen(
            controller: GameController.local(
              setup: _setup,
              whiteName: s.passWhiteName,
              blackName: s.passBlackName,
            ),
          ),
        ),
      );
      return;
    }
    AppSettings.instance.lastSetup = _setup;
    AppSettings.instance.save();
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) => LobbyScreen(
              setup: _setup, privateGame: AppSettings.instance.hostPrivate)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(_local ? 'Pass and play' : 'Host a game')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              _variantSection(),
              _timeSection(),
              if (_setup.variant != Variant.custom) _oddsSection(),
              if (_local) _playersSection() else ...[
                _colorSection(),
                _visibilitySection(),
              ],
              const SizedBox(height: 28),
              PrimaryButton(
                label: _local ? 'Start game' : 'Create game',
                icon: Icons.play_arrow_rounded,
                onPressed: _create,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- variant
  Widget _variantSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Variant'),
        SegmentedButton<Variant>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: Variant.standard, label: Text('Standard')),
            ButtonSegment(
                value: Variant.chess960, label: Text('Freestyle 960')),
            ButtonSegment(value: Variant.custom, label: Text('Custom')),
          ],
          selected: {_setup.variant},
          onSelectionChanged: (v) => setState(() => _setup.variant = v.first),
        ),
        if (_setup.variant == Variant.chess960) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('New random position every game',
                style: TextStyle(color: AppColors.textBright)),
            subtitle: const Text(
                'Pieces on the back rank are shuffled (Chess960 rules, both sides mirrored).'),
            value: _setup.random960,
            onChanged: (v) => setState(() => _setup.random960 = v),
          ),
          if (!_setup.random960)
            Row(
              children: [
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: _id960,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Position (0-959)'),
                    onChanged: (v) {
                      final n = int.tryParse(v);
                      if (n != null && n >= 0 && n < 960) {
                        setState(() => _setup.chess960Id = n);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Random position',
                  icon: const Icon(Icons.casino_outlined),
                  onPressed: () => setState(() {
                    _setup.chess960Id = Random().nextInt(960);
                    _id960.text = '${_setup.chess960Id}';
                  }),
                ),
              ],
            ),
        ],
        if (_setup.variant != Variant.standard) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _setup.variant == Variant.chess960 && _setup.random960
                  ? Container(
                      width: 150,
                      height: 150,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Icon(Icons.shuffle,
                          size: 48, color: AppColors.textDim),
                    )
                  : MiniBoard(fen: _previewFen, size: 150),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _setup.variant == Variant.custom
                          ? 'Set up any position: remove pieces for custom odds, add extra ones, or paste a FEN.'
                          : 'Castling works as in Chess960: move your king onto the rook you want to castle with.',
                      style: const TextStyle(color: AppColors.textDim),
                    ),
                    if (_setup.variant == Variant.custom) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.edit),
                        label: const Text('Edit position'),
                        onPressed: () async {
                          final fen = await Navigator.push<String>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => BoardEditorScreen(
                                  initialFen: _setup.customFen),
                            ),
                          );
                          if (fen != null) {
                            setState(() => _setup.customFen = fen);
                          }
                        },
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'The host plays the colour chosen below; colours swap on rematch.',
                        style: TextStyle(color: AppColors.textDim, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ------------------------------------------------------------------- time
  Widget _timeSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Time control'),
        if (!_setup.hasTimeOdds || !_custom)
          LayoutBuilder(builder: (context, box) {
            final cols = box.maxWidth > 460 ? 4 : 3;
            final w = (box.maxWidth - (cols - 1) * 8) / cols;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in kTimePresets)
                  TimeTile(
                    width: w,
                    title: p.label,
                    subtitle: p.category,
                    selected: !_custom && _setup.hostTime == p,
                    onTap: () => setState(() {
                      _custom = false;
                      _setup.hostTime = p;
                      _setup.guestTime = p;
                    }),
                  ),
                TimeTile(
                  width: w,
                  title: 'Custom',
                  subtitle: _custom ? _setup.hostTime.label : 'Any time',
                  selected: _custom,
                  onTap: () => setState(() {
                    _custom = true;
                    if (_setup.hostTime.unlimited) {
                      _setup.hostTime = const TimeControl(600000, 0);
                      _setup.guestTime = _setup.hostTime;
                    }
                  }),
                ),
              ],
            );
          }),
        if (_custom) ...[
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Time odds',
                style: TextStyle(color: AppColors.textBright)),
            subtitle: const Text('Give each player a different clock'),
            value: _setup.hasTimeOdds,
            onChanged: (v) => setState(() {
              if (v) {
                final base = _setup.hostTime.unlimited
                    ? const TimeControl(600000, 0)
                    : _setup.hostTime;
                _setup.hostTime = base;
                _setup.guestTime = TimeControl(
                    max(15000, base.baseMs ~/ 2), base.incMs);
              } else {
                _setup.guestTime = _setup.hostTime;
              }
            }),
          ),
          if (_setup.hasTimeOdds) ...[
            TimeEditor(
              title: _local ? 'White\'s clock' : 'Your clock',
              value: _setup.hostTime,
              onChanged: (t) => setState(() => _setup.hostTime = t),
            ),
            const SizedBox(height: 8),
            TimeEditor(
              title: _local ? 'Black\'s clock' : 'Opponent\'s clock',
              value: _setup.guestTime,
              onChanged: (t) => setState(() => _setup.guestTime = t),
            ),
          ] else
            TimeEditor(
              title: 'Both players',
              value: _setup.hostTime,
              onChanged: (t) => setState(() {
                _setup.hostTime = t;
                _setup.guestTime = t;
              }),
            ),
        ],
      ],
    );
  }

  // ------------------------------------------------------------------- odds
  Widget _oddsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Material odds'),
        DropdownButtonFormField<OddsPreset>(
          initialValue: _setup.odds,
          items: [
            for (final o in OddsPreset.values)
              DropdownMenuItem(value: o, child: Text(o.label)),
          ],
          onChanged: (v) => setState(() => _setup.odds = v ?? OddsPreset.none),
        ),
        if (_setup.odds != OddsPreset.none) ...[
          const SizedBox(height: 10),
          SegmentedButton<OddsGiver>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                  value: OddsGiver.host,
                  label: Text(
                      _local ? 'White gives the odds' : 'I give the odds')),
              ButtonSegment(
                  value: OddsGiver.guest,
                  label: Text(_local
                      ? 'Black gives the odds'
                      : 'Opponent gives the odds')),
            ],
            selected: {_setup.oddsGiver},
            onSelectionChanged: (v) =>
                setState(() => _setup.oddsGiver = v.first),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MiniBoard(
                fen: applyOdds(_previewFen, _setup.odds, dc.Side.white),
                size: 120,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Preview with White giving odds. The missing piece is removed from whoever gives the odds, whichever colour they play. For any other handicap, pick "Custom" above and edit the position.',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ------------------------------------------------------ pass and play
  Widget _playersSection() {
    final s = AppSettings.instance;
    Widget field(TextEditingController t, dc.Side side, String label) =>
        TextField(
          controller: t,
          maxLength: 20,
          decoration: InputDecoration(
            labelText: label,
            counterText: '',
            prefixIcon: Padding(
              padding: const EdgeInsets.all(8),
              child: Image(
                  image: pieceImage(side, dc.Role.king), width: 28, height: 28),
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Players'),
        field(_whiteName, dc.Side.white, 'White'),
        const SizedBox(height: 10),
        field(_blackName, dc.Side.black, 'Black'),
        const SizedBox(height: 6),
        const Text('Colours swap on each rematch.',
            style: TextStyle(color: AppColors.textDim, fontSize: 13)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Flip the board after each move',
              style: TextStyle(color: AppColors.textBright)),
          subtitle: const Text(
              'The player whose turn it is always plays from the bottom.'),
          value: s.passAutoFlip,
          onChanged: (v) => setState(() {
            s.passAutoFlip = v;
            s.save();
          }),
        ),
      ],
    );
  }

  // ------------------------------------------------------------- who joins
  Widget _visibilitySection() {
    final s = AppSettings.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Who can join'),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
                value: false,
                icon: Icon(Icons.wifi_tethering),
                label: Text('Anyone nearby')),
            ButtonSegment(
                value: true,
                icon: Icon(Icons.qr_code_2),
                label: Text('QR code only')),
          ],
          selected: {s.hostPrivate},
          onSelectionChanged: (v) => setState(() {
            s.hostPrivate = v.first;
            s.save();
          }),
        ),
        const SizedBox(height: 6),
        Text(
          s.hostPrivate
              ? 'Your game is hidden. Your opponent scans your QR code, or types your address and a 4-digit join code.'
              : 'Your game is shown to everyone on this Wi-Fi or hotspot. They can also scan your QR code.',
          style: const TextStyle(color: AppColors.textDim, fontSize: 13),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ color
  Widget _colorSection() {
    Widget choice(ColorChoice c, Widget icon, String label) {
      final selected = _setup.colorChoice == c;
      return Expanded(
        child: InkWell(
          onTap: () => setState(() => _setup.colorChoice = c),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected ? AppColors.surfaceHigh : AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: selected ? AppColors.green : Colors.transparent,
                  width: 2),
            ),
            child: Column(
              children: [
                SizedBox(height: 48, width: 48, child: icon),
                const SizedBox(height: 4),
                Text(label,
                    style: TextStyle(
                        color:
                            selected ? AppColors.textBright : AppColors.text)),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Your colour'),
        Row(
          children: [
            choice(ColorChoice.white,
                Image(image: pieceImage(dc.Side.white, dc.Role.king)), 'White'),
            const SizedBox(width: 8),
            choice(
                ColorChoice.random,
                Stack(children: [
                  ClipRect(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: 0.5,
                      child: Image(
                          image: pieceImage(dc.Side.white, dc.Role.king)),
                    ),
                  ),
                  Positioned.fill(
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.centerRight,
                        widthFactor: 0.5,
                        child: Image(
                            image: pieceImage(dc.Side.black, dc.Role.king)),
                      ),
                    ),
                  ),
                ]),
                'Random'),
            const SizedBox(width: 8),
            choice(ColorChoice.black,
                Image(image: pieceImage(dc.Side.black, dc.Role.king)), 'Black'),
          ],
        ),
      ],
    );
  }
}

class TimeTile extends StatelessWidget {
  const TimeTile({
    super.key,
    required this.width,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });
  final double width;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: selected ? AppColors.surfaceHigh : AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: selected ? AppColors.green : Colors.transparent,
                width: 2),
          ),
          child: Column(
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textBright)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style:
                      const TextStyle(fontSize: 13, color: AppColors.textDim)),
            ],
          ),
        ),
      ),
    );
  }
}

class TimeEditor extends StatelessWidget {
  const TimeEditor(
      {super.key,
      required this.title,
      required this.value,
      required this.onChanged,
      this.incrementLabel = 'Increment'});
  final String title;
  final String incrementLabel;
  final TimeControl value;
  final ValueChanged<TimeControl> onChanged;

  int _nearestMinuteIdx(double minutes) {
    var best = 0;
    for (var i = 0; i < _minuteSteps.length; i++) {
      if ((_minuteSteps[i] - minutes).abs() <
          (_minuteSteps[best] - minutes).abs()) {
        best = i;
      }
    }
    return best;
  }

  int _nearestIncIdx(int secs) {
    var best = 0;
    for (var i = 0; i < _incSteps.length; i++) {
      if ((_incSteps[i] - secs).abs() < (_incSteps[best] - secs).abs()) {
        best = i;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final minutes = value.baseMs / 60000;
    final inc = value.incMs ~/ 1000;
    final mi = _nearestMinuteIdx(minutes);
    final ii = _nearestIncIdx(inc);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(title,
                  style: const TextStyle(
                      color: AppColors.textBright,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(value.label,
                  style: const TextStyle(
                      color: AppColors.green,
                      fontWeight: FontWeight.w700,
                      fontSize: 18)),
            ],
          ),
          const SizedBox(height: 6),
          Text('Minutes: ${formatMinutes(value.baseMs)}',
              style: const TextStyle(color: AppColors.textDim)),
          Slider(
            value: mi.toDouble(),
            min: 0,
            max: (_minuteSteps.length - 1).toDouble(),
            divisions: _minuteSteps.length - 1,
            onChanged: (v) {
              var base = (_minuteSteps[v.round()] * 60000).round();
              var incMs = value.incMs;
              if (base == 0 && incMs == 0) incMs = 1000; // 0+0 is impossible
              onChanged(TimeControl(base, incMs));
            },
          ),
          Text('$incrementLabel: $inc seconds',
              style: const TextStyle(color: AppColors.textDim)),
          Slider(
            value: ii.toDouble(),
            min: 0,
            max: (_incSteps.length - 1).toDouble(),
            divisions: _incSteps.length - 1,
            onChanged: (v) {
              var incMs = _incSteps[v.round()] * 1000;
              var base = value.baseMs;
              if (base == 0 && incMs == 0) base = 15000;
              onChanged(TimeControl(base, incMs));
            },
          ),
        ],
      ),
    );
  }
}
