import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../premove.dart';
import '../settings.dart';
import '../update/updater.dart';
import '../version.dart';
import 'theme.dart';
import 'update_dialog.dart';

Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => const _SettingsSheet(),
  );
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet();

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            const Text('Settings',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textBright)),
            const SectionTitle('Board'),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final t in BoardTheme.values)
                  _ThemeSwatch(
                    theme: t,
                    selected: s.boardTheme == t,
                    onTap: () {
                      s.boardTheme = t;
                      s.save();
                    },
                  ),
              ],
            ),
            const SectionTitle('Pieces'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in pieceSetChoices)
                  Tooltip(
                    message: p.label,
                    child: InkWell(
                      onTap: () {
                        s.pieceSet = p;
                        s.save();
                      },
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        width: 64,
                        height: 64,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: s.boardTheme.scheme.lightSquare,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: s.pieceSet == p
                                ? AppColors.green
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                                child: Image(
                                    image:
                                        p.assets[cg.PieceKind.whiteKnight]!)),
                            Expanded(
                                child: Image(
                                    image:
                                        p.assets[cg.PieceKind.blackQueen]!)),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SectionTitle('Gameplay'),
            _toggle('Sounds', s.sounds, (v) => s.sounds = v),
            _toggle('Show legal moves', s.showLegalMoves,
                (v) => s.showLegalMoves = v),
            _toggle('Board coordinates', s.coordinates,
                (v) => s.coordinates = v),
            const SizedBox(height: 6),
            const Text('Premoves (moving during the opponent\'s turn)',
                style: TextStyle(color: AppColors.textBright)),
            const SizedBox(height: 8),
            SegmentedButton<PremoveMode>(
              showSelectedIcon: false,
              segments: [
                for (final m in PremoveMode.values)
                  ButtonSegment(value: m, label: Text(m.label)),
              ],
              selected: {s.premoveMode},
              onSelectionChanged: (v) {
                s.premoveMode = v.first;
                s.save();
              },
            ),
            const SizedBox(height: 4),
            const Text(
              'Multiple: queue several moves, like on chess.com. Right-click or press Esc (PC), or tap Cancel, to clear them.',
              style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            _toggle('Always promote to queen', s.autoQueen,
                (v) => s.autoQueen = v),
            _toggle('Piece animation', s.animations, (v) => s.animations = v),
            const SectionTitle('About'),
            Text('Local Chess $kAppVersion',
                style: const TextStyle(color: AppColors.textBright, fontSize: 15)),
            const SizedBox(height: 4),
            const Text(
              'Checks GitHub for updates when it starts (only when online).',
              style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            if (Updater.instance.supported)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => checkForUpdatesNow(context),
                  icon: const Icon(Icons.system_update),
                  label: const Text('Check for updates'),
                ),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _showStockfishLicence(context),
                child: const Text('Stockfish 19 licence (GPLv3)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> _showStockfishLicence(BuildContext context) async {
    String text;
    try {
      text = await rootBundle.loadString('assets/licenses/stockfish-COPYING.txt');
    } catch (_) {
      text = 'GNU General Public License v3.';
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stockfish'),
        content: SizedBox(
          width: 560,
          height: 420,
          child: SingleChildScrollView(
            child: Text(
              'Local Chess includes Stockfish 19, a free chess engine by the '
              'Stockfish developers, unmodified. Its source code is available at '
              'https://github.com/official-stockfish/Stockfish/tree/sf_19\n\n$text',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _toggle(String label, bool value, void Function(bool) set) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(color: AppColors.textBright)),
      value: value,
      onChanged: (v) {
        set(v);
        AppSettings.instance.save();
      },
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch(
      {required this.theme, required this.selected, required this.onTap});
  final BoardTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sc = theme.scheme;
    return Tooltip(
      message: theme.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: selected ? AppColors.green : Colors.transparent,
                width: 3),
          ),
          padding: const EdgeInsets.all(2),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              width: 56,
              height: 56,
              child: GridView.count(
                crossAxisCount: 2,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  ColoredBox(color: sc.lightSquare),
                  ColoredBox(color: sc.darkSquare),
                  ColoredBox(color: sc.darkSquare),
                  ColoredBox(color: sc.lightSquare),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
