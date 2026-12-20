import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

import '../game_controller.dart';
import '../settings.dart';
import 'theme.dart';

cg.Side cgSide(dc.Side s) => s == dc.Side.white ? cg.Side.white : cg.Side.black;

AssetImage pieceImage(dc.Side color, dc.Role role, {cg.PieceSet? set}) {
  final s = set ?? AppSettings.instance.pieceSet;
  final kind = cg.Piece(
          color: cgSide(color), role: cg.Role.values.byName(role.name))
      .kind;
  return s.assets[kind]!;
}

// ---------------------------------------------------------------------------
// Clock
// ---------------------------------------------------------------------------

String formatClock(int ms) {
  if (ms >= 3600000) {
    final h = ms ~/ 3600000;
    final m = (ms % 3600000) ~/ 60000;
    final s = (ms % 60000) ~/ 1000;
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  final m = ms ~/ 60000;
  final s = (ms % 60000) ~/ 1000;
  final base = '$m:${s.toString().padLeft(2, '0')}';
  if (ms < 10000) return '$base.${(ms % 1000) ~/ 100}';
  return base;
}

class ClockView extends StatelessWidget {
  const ClockView({
    super.key,
    required this.controller,
    required this.side,
    this.large = false,
  });

  final GameController controller;
  final dc.Side side;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.clockTick,
      builder: (context, _, _) {
        // While looking at an earlier move, show the time each player had
        // then; otherwise the live clock.
        final ms = controller.displayMs(side);
        final active = controller.isLive && controller.clockRunning == side;
        final low = ms < 10000 && !controller.info!.timeOf(side).unlimited;
        final Color bg;
        final Color fg;
        if (active && low) {
          bg = const Color(0xffb33430);
          fg = Colors.white;
        } else if (active) {
          bg = const Color(0xffe8e6e3);
          fg = const Color(0xff1f1e1c);
        } else {
          bg = const Color(0xff2b2a27);
          fg = low && ms > 0 ? const Color(0xffe06c66) : const Color(0xff9d9b98);
        }
        return AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(
              horizontal: large ? 18 : 12, vertical: large ? 8 : 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            formatClock(ms),
            style: TextStyle(
              color: fg,
              fontSize: large ? 38 : 26,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              height: 1.15,
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Player bar with material difference
// ---------------------------------------------------------------------------

const _roleValues = {
  dc.Role.queen: 9,
  dc.Role.rook: 5,
  dc.Role.bishop: 3,
  dc.Role.knight: 3,
  dc.Role.pawn: 1,
};

/// Pieces [side] is "up" compared to the opponent, and the point difference.
(List<dc.Role>, int) materialAdvantage(dc.Board board, dc.Side side) {
  final roles = <dc.Role>[];
  var score = 0;
  for (final role in _roleValues.keys) {
    final mine = board.piecesOf(side, role).size;
    final theirs = board.piecesOf(side.opposite, role).size;
    final diff = mine - theirs;
    score += diff * _roleValues[role]!;
    for (var i = 0; i < diff; i++) {
      roles.add(role);
    }
  }
  return (roles, score);
}

class PlayerBar extends StatelessWidget {
  const PlayerBar({
    super.key,
    required this.controller,
    required this.side,
    required this.name,
    required this.online,
    this.showClock = true,
  });

  final GameController controller;
  final dc.Side side;
  final String name;

  /// Connection dot; null hides it (pass and play).
  final bool? online;
  final bool showClock;

  @override
  Widget build(BuildContext context) {
    final board = controller.shownPosition.board;
    final (roles, score) = materialAdvantage(board, side);
    final unlimited = controller.info!.timeOf(side).unlimited &&
        controller.info!.timeOf(side.opposite).unlimited;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Image(image: pieceImage(side, dc.Role.king)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textBright,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (online != null) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.circle,
                          size: 9,
                          color: online! ? AppColors.green : AppColors.textDim),
                    ],
                  ],
                ),
                SizedBox(
                  height: 18,
                  child: Row(
                    children: [
                      for (final r in roles)
                        Padding(
                          padding: const EdgeInsets.only(right: 0),
                          child: Image(
                              image: pieceImage(side.opposite, r),
                              width: 16,
                              height: 16),
                        ),
                      if (score > 0)
                        Text(' +$score',
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.textDim)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (showClock && !unlimited)
            ClockView(controller: controller, side: side),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Move lists
// ---------------------------------------------------------------------------

class _MoveEntry {
  _MoveEntry(this.ply, this.label, this.number, this.white);
  final int ply; // position index after this move
  final String label;
  final int number;
  final bool white;
}

List<_MoveEntry> _entries(GameController c) {
  final start = c.positions.first;
  var number = start.fullmoves;
  var white = start.turn == dc.Side.white;
  final out = <_MoveEntry>[];
  for (var i = 0; i < c.sans.length; i++) {
    out.add(_MoveEntry(i + 1, c.sans[i], number, white));
    if (!white) number++;
    white = !white;
  }
  return out;
}

/// Horizontal scrolling move list (phones), like lichess mobile.
class MoveStrip extends StatefulWidget {
  const MoveStrip({super.key, required this.controller});
  final GameController controller;
  @override
  State<MoveStrip> createState() => _MoveStripState();
}

class _MoveStripState extends State<MoveStrip> {
  final _scroll = ScrollController();
  final _currentKey = GlobalKey();

  @override
  void didUpdateWidget(covariant MoveStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _currentKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            alignment: 0.5, duration: const Duration(milliseconds: 150));
      } else if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final current = c.viewIndex ?? c.positions.length - 1;
    final entries = _entries(c);
    return Container(
      height: 38,
      color: AppColors.surface,
      child: entries.isEmpty
          ? const Center(
              child: Text('Game started — good luck!',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13)))
          : ListView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              children: [
                for (final e in entries) ...[
                  if (e.white || e.ply == 1)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 2),
                      child: Center(
                        child: Text(
                          e.white ? '${e.number}.' : '${e.number}...',
                          style: const TextStyle(
                              color: AppColors.textDim, fontSize: 14),
                        ),
                      ),
                    ),
                  _MoveChip(
                    key: e.ply == current ? _currentKey : null,
                    label: e.label,
                    selected: e.ply == current,
                    onTap: () => c.viewPly(e.ply),
                  ),
                ],
              ],
            ),
    );
  }
}

class _MoveChip extends StatelessWidget {
  const _MoveChip(
      {super.key,
      required this.label,
      required this.selected,
      required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? AppColors.surfaceHigh : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.textBright : AppColors.text,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              fontSize: 15,
            ),
          ),
        ),
      ),
    );
  }
}

/// Two-column move table (wide screens), like lichess desktop.
class MoveTable extends StatefulWidget {
  const MoveTable({super.key, required this.controller});
  final GameController controller;
  @override
  State<MoveTable> createState() => _MoveTableState();
}

class _MoveTableState extends State<MoveTable> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant MoveTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller.isLive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final current = c.viewIndex ?? c.positions.length - 1;
    final entries = _entries(c);
    // Group into rows: number, white move, black move.
    final rows = <(int, _MoveEntry?, _MoveEntry?)>[];
    for (final e in entries) {
      if (e.white) {
        rows.add((e.number, e, null));
      } else if (rows.isNotEmpty &&
          rows.last.$1 == e.number &&
          rows.last.$3 == null) {
        rows[rows.length - 1] = (e.number, rows.last.$2, e);
      } else {
        rows.add((e.number, null, e));
      }
    }
    String? clockOf(_MoveEntry e) {
      final i = e.ply - 1;
      if (i >= c.moveClocks.length) return null;
      final ms = c.moveClocks[i];
      return ms == null ? null : formatClock(ms);
    }

    Widget cell(_MoveEntry? e) => Expanded(
          child: e == null
              ? const SizedBox(height: 30)
              : InkWell(
                  onTap: () => c.viewPly(e.ply),
                  child: Container(
                    height: 30,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    color: e.ply == current ? const Color(0xff3d5a73) : null,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            e.label,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: e.ply == current
                                  ? Colors.white
                                  : AppColors.textBright,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (clockOf(e) case final t?)
                          Text(
                            t,
                            style: TextStyle(
                              color: e.ply == current
                                  ? Colors.white70
                                  : AppColors.textDim,
                              fontSize: 11.5,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        );
    if (rows.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Moves will appear here.',
              style: TextStyle(color: AppColors.textDim)),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final r = rows[i];
        return Container(
          color: i.isOdd ? const Color(0xff2a2826) : null,
          child: Row(
            children: [
              Container(
                width: 44,
                height: 30,
                alignment: Alignment.center,
                color: const Color(0xff302e2c),
                child: Text('${r.$1}',
                    style: const TextStyle(color: AppColors.textDim)),
              ),
              cell(r.$2),
              cell(r.$3),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Static mini board (previews)
// ---------------------------------------------------------------------------

class MiniBoard extends StatelessWidget {
  const MiniBoard({super.key, required this.fen, this.size = 180});
  final String fen;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.instance;
    return cg.Board(
      size: size,
      settings: cg.BoardSettings(
        colorScheme: s.boardTheme.scheme,
        pieceAssets: s.pieceSet.assets,
        enableCoordinates: false,
        animationDuration: Duration.zero,
        borderRadius: const BorderRadius.all(Radius.circular(4)),
      ),
      data: cg.BoardData(
        interactableSide: cg.InteractableSide.none,
        orientation: cg.Side.white,
        fen: fen,
      ),
    );
  }
}
