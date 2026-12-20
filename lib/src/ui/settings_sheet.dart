import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/material.dart';

import '../settings.dart';
import 'theme.dart';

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
            _toggle('Premoves (move during opponent\'s turn)', s.premoves,
                (v) => s.premoves = v),
            _toggle('Always promote to queen', s.autoQueen,
                (v) => s.autoQueen = v),
            _toggle('Piece animation', s.animations, (v) => s.animations = v),
          ],
        ),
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
