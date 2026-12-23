import 'dart:io';
import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../analysis/analysis_controller.dart';
import '../analysis/analysis_tree.dart';
import '../engine/stockfish.dart';
import '../library/game_record.dart';
import '../library/game_store.dart';
import '../models.dart';
import '../pgn.dart';
import '../settings.dart';
import 'board_editor.dart';
import 'board_extras.dart';
import 'pgn_actions.dart';
import 'settings_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

/// Analysis board with Stockfish, like chess.com's / lichess' analysis:
/// evaluation bar, engine lines, best-move arrows, threats, variations.
class AnalysisScreen extends StatefulWidget {
  const AnalysisScreen({
    super.key,
    required this.tree,
    this.record,
    this.unsavedImport = false,
    this.startAtEnd = false,
  });

  /// A saved game ("My games" or a just-finished game).
  factory AnalysisScreen.forRecord(GameRecord r) =>
      AnalysisScreen(tree: treeFromRecord(r), record: r);

  /// An empty board from the standard starting position.
  factory AnalysisScreen.board({String fen = kStandardFen}) =>
      AnalysisScreen(tree: AnalysisTree.fromFen(fen));

  /// A game read from a PGN (not saved yet).
  factory AnalysisScreen.imported(ImportedGame g) =>
      AnalysisScreen(tree: g.tree, unsavedImport: true);

  final AnalysisTree tree;
  final GameRecord? record;
  final bool unsavedImport;
  final bool startAtEnd;

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen>
    with WidgetsBindingObserver {
  late final AnalysisController c;
  final _shapes = UserShapes();
  final _focus = FocusNode();
  bool _flipped = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    c = AnalysisController(widget.tree,
        record: widget.record,
        start: widget.startAtEnd ? widget.tree.root.mainlineEnd : widget.tree.root);
    // Show the game from the player's side.
    _flipped = widget.record?.myColor == dc.Side.black;
    c.addListener(_onChange);
    _shapes.addListener(_onChange);
    AppSettings.instance.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
    c.startEngineIfWanted();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings.instance.removeListener(_onChange);
    c.removeListener(_onChange);
    c.dispose();
    _shapes.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      c.pause();
    } else if (state == AppLifecycleState.resumed) {
      c.resume();
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------- helpers

  AnalysisTree get tree => c.tree;
  dc.Position get pos => c.current.position;
  dc.Side get _bottom => _flipped ? dc.Side.black : dc.Side.white;

  String get _title {
    final w = tree.headers['White'], b = tree.headers['Black'];
    if (w != null && b != null && w != '?' && b != '?') return '$w vs $b';
    return 'Analysis board';
  }

  String? get _subtitle {
    final r = widget.record;
    final parts = <String>[];
    if (r != null) {
      if (r.finished) parts.add(r.resultText ?? r.result);
      if (r.timeLabel.isNotEmpty) parts.add(r.timeLabel);
      parts.add(_date(r.date));
    } else {
      final res = tree.headers['Result'];
      if (res != null && res != '*') parts.add(res);
      final ev = tree.headers['Event'];
      if (ev != null && ev != '?' && ev.isNotEmpty) parts.add(ev);
    }
    return parts.isEmpty ? null : parts.join('  •  ');
  }

  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void _snack(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t), duration: const Duration(seconds: 2)));

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        c.back();
      case LogicalKeyboardKey.arrowRight:
        c.forward();
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.home:
        c.toStart();
      case LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.end:
        c.toEnd();
      case LogicalKeyboardKey.keyF:
        setState(() => _flipped = !_flipped);
      case LogicalKeyboardKey.keyE:
        c.setEngineOn(!c.engineOn);
      case LogicalKeyboardKey.escape:
        _shapes.clear();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // -------------------------------------------------------------- actions

  Future<void> _export() => showPgnExportSheet(
        context,
        () => treeToPgn(tree),
        title: 'Export PGN (with your variations)',
        fileName: pgnFileName(tree.headers),
      );

  Future<void> _import() async {
    final games = await showPgnImportDialog(context);
    if (games == null || !mounted) return;
    final g = await pickImportedGame(context, games);
    if (g == null || !mounted) return;
    Navigator.pushReplacement(context,
        MaterialPageRoute(builder: (_) => AnalysisScreen.imported(g)));
  }

  Future<void> _setUpPosition() async {
    final fen = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => BoardEditorScreen(initialFen: pos.fen)),
    );
    if (fen == null || !mounted) return;
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => AnalysisScreen.board(fen: fen)));
  }

  Future<void> _saveImported() async {
    await GameStore.instance.save(recordFromTree(tree, id: GameStore.newId()));
    setState(() => _saved = true);
    _snack('Saved to My games');
  }

  Future<void> _delete() async {
    final r = widget.record;
    if (r == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this game?'),
        content: const Text('It will be removed from My games on this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await GameStore.instance.delete([r.id]);
    if (mounted) Navigator.pop(context);
  }

  void _openMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        void run(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: const Text('Engine & display settings'),
                  onTap: () => run(_openEngineSettings),
                ),
                ListTile(
                  leading: const Icon(Icons.swap_vert),
                  title: const Text('Flip board'),
                  onTap: () => run(() => setState(() => _flipped = !_flipped)),
                ),
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('Export PGN'),
                  onTap: () => run(_export),
                ),
                ListTile(
                  leading: const Icon(Icons.content_copy),
                  title: const Text('Copy position (FEN)'),
                  onTap: () => run(() {
                    Clipboard.setData(ClipboardData(text: pos.fen));
                    _snack('FEN copied');
                  }),
                ),
                if (widget.unsavedImport && !_saved)
                  ListTile(
                    leading: const Icon(Icons.bookmark_add_outlined),
                    title: const Text('Save to My games'),
                    onTap: () => run(_saveImported),
                  ),
                ListTile(
                  leading: const Icon(Icons.file_open_outlined),
                  title: const Text('Import PGN'),
                  onTap: () => run(_import),
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Set up a position'),
                  onTap: () => run(_setUpPosition),
                ),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Board & pieces'),
                  onTap: () => run(() => showSettingsSheet(context)),
                ),
                if (widget.record != null)
                  ListTile(
                    leading: const Icon(Icons.delete_outline, color: AppColors.red),
                    title: const Text('Delete game'),
                    onTap: () => run(_delete),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openEngineSettings() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _EngineSettingsSheet(onChanged: c.settingsChanged),
    );
  }

  void _moveMenu(AnalysisNode node) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('${node.moveNumberLabel} ${node.san}',
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textBright)),
            ),
            if (!node.isMainline)
              ListTile(
                leading: const Icon(Icons.vertical_align_top),
                title: const Text('Make main line'),
                onTap: () {
                  Navigator.pop(ctx);
                  c.makeMainline(node);
                },
              ),
            if (node.parent != null && node.parent!.children.first != node)
              ListTile(
                leading: const Icon(Icons.arrow_upward),
                title: const Text('Promote variation'),
                onTap: () {
                  Navigator.pop(ctx);
                  c.promote(node);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.red),
              title: const Text('Delete from here'),
              onTap: () {
                Navigator.pop(ctx);
                c.deleteFrom(node);
              },
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final sub = _subtitle;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: sub == null ? 56 : 52,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_title, style: const TextStyle(fontSize: 16), overflow: TextOverflow.ellipsis),
              if (sub != null)
                Text(sub,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, color: AppColors.textDim, fontWeight: FontWeight.w400)),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Flip board (F)',
              icon: const Icon(Icons.swap_vert),
              onPressed: () => setState(() => _flipped = !_flipped),
            ),
            IconButton(
              tooltip: 'Menu',
              icon: const Icon(Icons.more_vert),
              onPressed: _openMenu,
            ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= box.maxHeight * 1.15 && box.maxWidth >= 700;
            return wide ? _wide(box) : _narrow(box);
          }),
        ),
      ),
    );
  }

  bool get _hasClocks {
    for (AnalysisNode? n = tree.root.mainlineEnd; n != null && !n.isRoot; n = n.parent) {
      if (n.clock != null) return true;
    }
    return false;
  }

  Duration? _clockAt(dc.Side side) {
    for (AnalysisNode? n = c.current; n != null && !n.isRoot; n = n.parent) {
      if (n.parent!.position.turn == side && n.clock != null) return n.clock;
    }
    final r = widget.record;
    final tc = side == dc.Side.white ? r?.whiteTime : r?.blackTime;
    if (tc != null && !tc.unlimited) return Duration(milliseconds: tc.baseMs);
    return null;
  }

  String _nameOf(dc.Side s) {
    final n = tree.headers[s == dc.Side.white ? 'White' : 'Black'];
    return n == null || n.isEmpty || n == '?' ? sideName(s) : n;
  }

  Widget _playerStrip(dc.Side side) {
    final (roles, score) = materialAdvantage(pos.board, side);
    final clock = _hasClocks ? _clockAt(side) : null;
    final toMove = pos.turn == side;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh,
              borderRadius: BorderRadius.circular(4),
            ),
            padding: const EdgeInsets.all(2),
            child: Image(image: pieceImage(side, dc.Role.king)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(_nameOf(side),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppColors.textBright,
                          fontWeight: FontWeight.w600,
                          fontSize: 14.5)),
                ),
                const SizedBox(width: 8),
                for (final r in roles)
                  Image(image: pieceImage(side.opposite, r), width: 15, height: 15),
                if (score > 0)
                  Text(' +$score',
                      style: const TextStyle(fontSize: 12, color: AppColors.textDim)),
              ],
            ),
          ),
          if (clock != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: toMove ? AppColors.textBright : AppColors.surfaceHigh,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                formatClock(clock.inMilliseconds),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: toMove ? AppColors.background : AppColors.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }

  ISet<cg.Shape> get _engineShapes {
    final s = AppSettings.instance;
    final out = <cg.Shape>[];
    if (c.engineOn && s.showEngineArrows) {
      final e = c.eval;
      if (e != null) {
        final seen = <String>{};
        for (final line in e.lines) {
          final m = dc.Move.parse(line.moves.first);
          if (m is! dc.NormalMove || !pos.isLegal(m)) continue;
          final d = displayMoveOf(pos, m);
          if (!seen.add('${d.from}${d.to}')) continue;
          final best = line.multipv == 1;
          out.add(cg.Arrow(
            color: best ? kEngineBestColor : kEngineOtherColor,
            orig: d.from,
            dest: d.to,
            scale: best ? 1.0 : 0.65,
          ));
        }
      }
    }
    final t = c.threat;
    if (t != null && t.moves.isNotEmpty) {
      final m = dc.Move.parse(t.moves.first);
      if (m is dc.NormalMove) {
        out.add(cg.Arrow(color: kThreatColor, orig: m.from.name, dest: m.to.name, scale: 0.8));
      }
    }
    return ISet([...out, ..._shapes.shapes]);
  }

  ValidMovesCache? _validCache;

  cg.ValidMoves get _validMoves {
    final fen = pos.fen;
    if (_validCache?.fen == fen) return _validCache!.moves;
    final map = dc.makeLegalMoves(pos);
    final moves = IMap({
      for (final e in map.entries) e.key.name: ISet({for (final s in e.value) s.name}),
    });
    _validCache = ValidMovesCache(fen, moves);
    return moves;
  }

  Widget _board(double size) {
    final orientation = cgSide(_bottom);
    final node = c.current;
    final board = cg.Board(
      size: size,
      // The board loses some colour while we're off the game's own moves.
      settings: withFade(
          AppSettings.instance.boardSettings().copyWith(drawShape: _shapes.drawOptions),
          c.isOffGame),
      data: cg.BoardData(
        interactableSide: pos.isGameOver ? cg.InteractableSide.none : cg.InteractableSide.both,
        orientation: orientation,
        fen: pos.fen,
        sideToMove: cgSide(pos.turn),
        lastMove: node.isRoot ? null : displayMoveOf(node.parent!.position, node.move!),
        validMoves: _validMoves,
        isCheck: pos.isCheck,
        shapes: _engineShapes,
      ),
      onMove: (move, {isDrop, isPremove}) {
        if (c.playMove(move)) _shapes.clear();
      },
    );
    return RightClickShapes(
      size: size,
      orientation: orientation,
      shapes: _shapes,
      child: board,
    );
  }

  /// Evaluation for the bar: engine score, or the game result when the
  /// position is over.
  (double, String) get _barValue {
    if (pos.isCheckmate) {
      return (pos.turn == dc.Side.white ? -1 : 1, pos.turn == dc.Side.white ? '0-1' : '1-0');
    }
    if (pos.isStalemate || pos.isInsufficientMaterial) return (0, '½-½');
    final best = c.eval?.best;
    if (best == null || !c.engineOn) return (0, '');
    return (best.whiteChances, best.label);
  }

  Widget _evalBar(double height, {double width = 16}) {
    final (v, label) = _barValue;
    return _EvalBar(
      height: height,
      width: width,
      whiteChances: v,
      label: label,
      whiteAtBottom: _bottom == dc.Side.white,
    );
  }

  // ------------------------------------------------------------- layouts

  bool get _engineUsable => c.engineOn && c.engineError == null;

  Widget _narrow(BoxConstraints box) {
    final s = AppSettings.instance;
    final showBar = s.showEvalBar && _engineUsable;
    const barW = 14.0;
    final showLines = s.showEngineLines && _engineUsable;
    final engineH = 44.0 + (showLines ? 30.0 * s.engineLines : 0);
    const reserved = 2 * 34 + 56 + 110.0;
    final boardSize = math.min(
      box.maxWidth - (showBar ? barW + 2 : 0),
      math.max(200.0, box.maxHeight - reserved - engineH),
    );
    final top = _bottom.opposite;
    return Column(
      children: [
        _EngineHeader(c: c, onSettings: _openEngineSettings),
        if (showLines) _EngineLines(c: c),
        _playerStrip(top),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (showBar) ...[_evalBar(boardSize, width: barW), const SizedBox(width: 2)],
            _board(boardSize),
          ],
        ),
        _playerStrip(_bottom),
        Expanded(
          child: Container(
            width: double.infinity,
            color: AppColors.surface,
            child: _MoveTree(c: c, onLongPress: _moveMenu),
          ),
        ),
        _navBar(),
      ],
    );
  }

  Widget _wide(BoxConstraints box) {
    final s = AppSettings.instance;
    final showBar = s.showEvalBar && _engineUsable;
    const panelWidth = 400.0;
    final boardSize = math.max(
        260.0, math.min(box.maxHeight - 24 - 2 * 34, box.maxWidth - panelWidth - 72));
    final top = _bottom.opposite;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                if (showBar) ...[_evalBar(boardSize, width: 22), const SizedBox(width: 6)],
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(width: boardSize, child: _playerStrip(top)),
                    _board(boardSize),
                    SizedBox(width: boardSize, child: _playerStrip(_bottom)),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(
            width: panelWidth,
            height: boardSize + 2 * 34,
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(6),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _EngineHeader(c: c, onSettings: _openEngineSettings),
                  if (s.showEngineLines && _engineUsable) _EngineLines(c: c),
                  const Divider(height: 1),
                  Expanded(child: _MoveTree(c: c, onLongPress: _moveMenu)),
                  const Divider(height: 1),
                  _navBar(compact: true),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }

  Widget _navBar({bool compact = false}) {
    Widget b(IconData icon, String tip, VoidCallback? f) => Expanded(
          child: IconButton(
            tooltip: tip,
            iconSize: compact ? 24 : 28,
            color: AppColors.textBright,
            disabledColor: AppColors.border,
            icon: Icon(icon),
            onPressed: f,
          ),
        );
    return Container(
      color: compact ? null : AppColors.surface,
      height: compact ? 48 : 56,
      child: Row(
        children: [
          if (!compact) b(Icons.menu, 'Menu', _openMenu),
          b(Icons.first_page, 'Start (↑)', c.canBack ? c.toStart : null),
          b(Icons.chevron_left, 'Back (←)', c.canBack ? c.back : null),
          b(Icons.chevron_right, 'Forward (→)', c.canForward ? c.forward : null),
          b(Icons.last_page, 'End (↓)', c.canForward ? c.toEnd : null),
          if (compact) b(Icons.more_horiz, 'Menu', _openMenu),
        ],
      ),
    );
  }
}

class ValidMovesCache {
  ValidMovesCache(this.fen, this.moves);
  final String fen;
  final cg.ValidMoves moves;
}

// ===========================================================================
// Engine header and lines
// ===========================================================================

class _EngineHeader extends StatelessWidget {
  const _EngineHeader({required this.c, required this.onSettings});
  final AnalysisController c;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final e = c.eval;
    final pos = c.current.position;
    String big = '';
    String small;
    if (!c.engineOn) {
      small = 'Engine off';
    } else if (c.engineError != null) {
      small = c.engineError!;
    } else if (c.engineStarting) {
      small = 'Starting Stockfish…';
    } else if (pos.isCheckmate) {
      big = '#';
      small = 'Checkmate';
    } else if (pos.isStalemate) {
      big = '½';
      small = 'Stalemate';
    } else if (e == null) {
      small = 'Analysing…';
    } else {
      big = e.best?.label ?? '';
      final s = AppSettings.instance;
      final limit = s.engineDepth > 0 ? '/${s.engineDepth}' : '';
      final speed = e.nps >= 1000000
          ? '${(e.nps / 1000000).toStringAsFixed(1)}M nodes/s'
          : '${(e.nps / 1000).round()}k nodes/s';
      small = 'Depth ${e.depth}$limit  •  $speed${e.finished ? '  •  done' : ''}';
    }
    return Container(
      color: AppColors.surfaceHigh,
      padding: const EdgeInsets.fromLTRB(4, 2, 2, 2),
      height: 44,
      child: Row(
        children: [
          Transform.scale(
            scale: 0.85,
            child: Switch(
              value: c.engineOn,
              onChanged: (v) => c.setEngineOn(v),
            ),
          ),
          if (big.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(big,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textBright,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.engineName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: AppColors.text, fontWeight: FontWeight.w600)),
                Text(small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11.5,
                        color: c.engineError != null ? AppColors.gold : AppColors.textDim)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Engine settings',
            icon: const Icon(Icons.tune, size: 20),
            onPressed: onSettings,
          ),
        ],
      ),
    );
  }
}

class _EngineLines extends StatelessWidget {
  const _EngineLines({required this.c});
  final AnalysisController c;

  @override
  Widget build(BuildContext context) {
    final count = AppSettings.instance.engineLines;
    final e = c.eval;
    final pos = c.current.position;
    return Column(
      children: [
        for (var i = 0; i < count; i++)
          SizedBox(
            height: 30,
            child: e == null || i >= e.lines.length
                ? const SizedBox.shrink()
                : _line(e.lines[i], pos),
          ),
      ],
    );
  }

  Widget _line(PvLine line, dc.Position pos) {
    final moves = AnalysisController.lineSan(pos, line.moves);
    final positive = (line.mate ?? line.cp ?? 0) >= 0;
    return Row(
      children: [
        Container(
          width: 58,
          margin: const EdgeInsets.fromLTRB(6, 4, 6, 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: positive ? const Color(0xffe8e6e3) : const Color(0xff403d39),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(line.label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: positive ? AppColors.background : AppColors.textBright,
                fontFeatures: const [FontFeature.tabularFigures()],
              )),
        ),
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var j = 0; j < moves.length; j++)
                InkWell(
                  onTap: () => c.playLine(line.moves, j + 1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Center(
                      child: Text.rich(TextSpan(children: [
                        if (moves[j].$1.isNotEmpty)
                          TextSpan(
                              text: '${moves[j].$1} ',
                              style: const TextStyle(color: AppColors.textDim)),
                        TextSpan(
                            text: moves[j].$2,
                            style: TextStyle(
                                color: j == 0 ? AppColors.textBright : AppColors.text,
                                fontWeight: j == 0 ? FontWeight.w700 : FontWeight.w500)),
                      ]), style: const TextStyle(fontSize: 13.5)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ===========================================================================
// Eval bar
// ===========================================================================

class _EvalBar extends StatelessWidget {
  const _EvalBar({
    required this.height,
    required this.width,
    required this.whiteChances,
    required this.label,
    required this.whiteAtBottom,
  });

  final double height;
  final double width;
  final double whiteChances; // -1..1
  final String label;
  final bool whiteAtBottom;

  @override
  Widget build(BuildContext context) {
    final whiteShare = ((whiteChances + 1) / 2).clamp(0.0, 1.0);
    final whiteH = height * whiteShare;
    final whiteWinning = whiteChances >= 0;
    final text = label.replaceFirst('+', '');
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Stack(
          children: [
            Container(color: const Color(0xff403d39)),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              left: 0,
              right: 0,
              top: whiteAtBottom ? null : 0,
              bottom: whiteAtBottom ? 0 : null,
              height: whiteH,
              child: Container(color: const Color(0xffefefef)),
            ),
            if (text.isNotEmpty && width >= 14)
              Positioned(
                left: 0,
                right: 0,
                top: whiteWinning == whiteAtBottom ? null : 2,
                bottom: whiteWinning == whiteAtBottom ? 2 : null,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Text(
                      text.replaceFirst('-', ''),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: whiteWinning ? AppColors.background : AppColors.textBright,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Move tree (main line + indented variations)
// ===========================================================================

class _MoveTree extends StatefulWidget {
  const _MoveTree({required this.c, required this.onLongPress});
  final AnalysisController c;
  final void Function(AnalysisNode) onLongPress;

  @override
  State<_MoveTree> createState() => _MoveTreeState();
}

class _MoveTreeState extends State<_MoveTree> {
  final _currentKey = GlobalKey();
  AnalysisNode? _lastCurrent;

  @override
  void didUpdateWidget(covariant _MoveTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(_lastCurrent, widget.c.current)) {
      _lastCurrent = widget.c.current;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _currentKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              alignment: 0.5, duration: const Duration(milliseconds: 120));
        }
      });
    }
  }

  Widget _token(AnalysisNode node, {required bool variation}) {
    final current = identical(node, widget.c.current);
    final nag = node.nags.isEmpty ? '' : _nagSymbol(node.nags.first);
    return InkWell(
      key: current ? _currentKey : null,
      onTap: () => widget.c.goTo(node),
      onLongPress: () => widget.onLongPress(node),
      onSecondaryTap: () => widget.onLongPress(node),
      borderRadius: BorderRadius.circular(3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        decoration: BoxDecoration(
          color: current ? const Color(0xff3d5a73) : null,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          '${node.san}$nag',
          style: TextStyle(
            fontSize: variation ? 13.5 : 15,
            fontWeight: variation ? FontWeight.w500 : FontWeight.w600,
            color: current
                ? Colors.white
                : (variation ? AppColors.text : AppColors.textBright),
          ),
        ),
      ),
    );
  }

  static String _nagSymbol(int nag) => switch (nag) {
        1 => '!',
        2 => '?',
        3 => '!!',
        4 => '??',
        5 => '!?',
        6 => '?!',
        _ => '',
      };

  Widget _number(String text, {required bool variation}) => Padding(
        padding: const EdgeInsets.only(left: 4, top: 3, bottom: 3),
        child: Text(text,
            style: TextStyle(
                fontSize: variation ? 13 : 14, color: AppColors.textDim)),
      );

  /// Rows for a line starting at [first]; variations become indented rows.
  List<Widget> _lineRows(AnalysisNode first, int indent) {
    final variation = indent > 0;
    final rows = <Widget>[];
    var tokens = <Widget>[];
    void flush() {
      if (tokens.isEmpty) return;
      rows.add(Container(
        margin: EdgeInsets.only(left: 12.0 * indent),
        padding: EdgeInsets.only(left: variation ? 6 : 0),
        decoration: variation
            ? const BoxDecoration(
                border: Border(left: BorderSide(color: AppColors.border, width: 2)))
            : null,
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: tokens,
        ),
      ));
      tokens = [];
    }

    AnalysisNode? node = first;
    var needNumber = true;
    while (node != null) {
      if (node.isWhiteMove || needNumber) {
        tokens.add(_number(node.moveNumberLabel, variation: variation));
      }
      tokens.add(_token(node, variation: variation));
      needNumber = false;
      if (node.comments.isNotEmpty) {
        tokens.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(node.comments.join(' '),
              style: const TextStyle(
                  fontSize: 12.5, color: AppColors.textDim, fontStyle: FontStyle.italic)),
        ));
        needNumber = true;
      }
      final siblings = node.parent!.children;
      if (identical(siblings.first, node) && siblings.length > 1) {
        flush();
        for (final v in siblings.skip(1)) {
          rows.addAll(_lineRows(v, indent + 1));
        }
        needNumber = true;
      }
      node = node.children.isEmpty ? null : node.children.first;
    }
    flush();
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final root = widget.c.tree.root;
    if (root.children.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Make a move on the board to start analysing.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textDim),
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ..._lineRows(root.children.first, 0),
          if (_resultText != null)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 4),
              child: Text(_resultText!,
                  style: const TextStyle(color: AppColors.textDim, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  String? get _resultText {
    final r = widget.c.tree.headers['Result'];
    if (r == null || r == '*') return null;
    final reason = widget.c.record?.resultText ?? widget.c.tree.headers['Termination'];
    return reason == null ? r : '$r  •  $reason';
  }
}

// ===========================================================================
// Engine settings
// ===========================================================================

class _EngineSettingsSheet extends StatelessWidget {
  const _EngineSettingsSheet({required this.onChanged});
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.instance;
    final maxThreads = math.max(2, Platform.numberOfProcessors);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        void set(VoidCallback f) {
          f();
          s.save();
          onChanged();
        }

        Widget toggle(String label, String sub, bool v, void Function(bool) f) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label, style: const TextStyle(color: AppColors.textBright)),
              subtitle: Text(sub, style: const TextStyle(color: AppColors.textDim, fontSize: 12.5)),
              value: v,
              onChanged: (x) => set(() => f(x)),
            );

        final threads = s.engineThreads > 0 ? s.engineThreads : StockfishEngine.defaultThreads;
        final hash = s.engineHashMb > 0 ? s.engineHashMb : StockfishEngine.defaultHashMb;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Analysis settings',
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textBright)),
                const SectionTitle('Engine lines'),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [for (var i = 1; i <= 5; i++) ButtonSegment(value: i, label: Text('$i'))],
                  selected: {s.engineLines},
                  onSelectionChanged: (v) => set(() => s.engineLines = v.first),
                ),
                const SectionTitle('Search depth'),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 18, label: Text('18')),
                    ButtonSegment(value: 25, label: Text('25')),
                    ButtonSegment(value: 30, label: Text('30')),
                    ButtonSegment(value: 40, label: Text('40')),
                    ButtonSegment(value: 0, label: Text('∞')),
                  ],
                  selected: {
                    [18, 25, 30, 40, 0].contains(s.engineDepth) ? s.engineDepth : 25
                  },
                  onSelectionChanged: (v) => set(() => s.engineDepth = v.first),
                ),
                const SizedBox(height: 4),
                const Text('Higher is stronger but slower. ∞ keeps thinking until you move on.',
                    style: TextStyle(color: AppColors.textDim, fontSize: 12.5)),
                const SectionTitle('Show'),
                toggle('Evaluation bar', 'Who is better, next to the board', s.showEvalBar,
                    (v) => s.showEvalBar = v),
                toggle('Best move arrows', 'Arrows for the engine\'s top moves',
                    s.showEngineArrows, (v) => s.showEngineArrows = v),
                toggle('Engine lines', 'The best continuations, with evaluations',
                    s.showEngineLines, (v) => s.showEngineLines = v),
                toggle('Threats', 'Red arrow: what the opponent would play if it were their move',
                    s.showThreats, (v) => s.showThreats = v),
                const SectionTitle('Performance'),
                Text('CPU threads: $threads',
                    style: const TextStyle(color: AppColors.textBright)),
                Slider(
                  value: threads.toDouble().clamp(1, maxThreads.toDouble()),
                  min: 1,
                  max: maxThreads.toDouble(),
                  divisions: math.max(1, maxThreads - 1),
                  label: '$threads',
                  onChanged: (v) => set(() => s.engineThreads = v.round()),
                ),
                Text('Memory (hash): $hash MB',
                    style: const TextStyle(color: AppColors.textBright)),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mb in const [16, 32, 64, 128, 256, 512, 1024])
                      ChoiceChip(
                        label: Text('$mb'),
                        selected: hash == mb,
                        onSelected: (_) => set(() => s.engineHashMb = mb),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'Stockfish 19 runs entirely on this device; no internet is used. '
                  'Stockfish is free software (GPLv3): stockfishchess.org',
                  style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
