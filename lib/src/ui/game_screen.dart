import 'dart:async';
import 'dart:math';

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../game_controller.dart';
import '../models.dart';
import '../platform.dart';
import '../settings.dart';
import 'settings_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

class GameScreen extends StatefulWidget {
  const GameScreen({super.key, required this.controller});
  final GameController controller;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  GameController get c => widget.controller;
  bool _flipped = false;
  bool _detached = false;
  bool _leaving = false;
  int _resultShownForGame = 0;
  Timer? _statusTimer;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    NativeBridge.instance.keepScreenOn(true);
    c.addListener(_onChange);
    c.toast.addListener(_onToast);
    AppSettings.instance.addListener(_onChange);
    // Refreshes "disconnected forâ€¦" banners.
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!c.connected && mounted) setState(() {});
    });
  }

  void _detach() {
    if (_detached) return;
    _detached = true;
    _statusTimer?.cancel();
    c.removeListener(_onChange);
    c.toast.removeListener(_onToast);
    AppSettings.instance.removeListener(_onChange);
  }

  @override
  void dispose() {
    _detach();
    _focus.dispose();
    NativeBridge.instance.keepScreenOn(false);
    // When leaving, c.leave() disposes it after the goodbye is sent.
    if (!_leaving) unawaited(c.leave());
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    final info = c.info;
    if (info != null && c.isOver && _resultShownForGame != info.number) {
      _resultShownForGame = info.number;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showResultDialog());
    }
  }

  void _onToast() {
    final t = c.toast.value;
    if (t == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(t), duration: const Duration(seconds: 2)));
    c.toast.value = null;
  }

  // ---------------------------------------------------------------- actions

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

  Future<void> _leave() async {
    if (c.hasGame && !c.isOver) {
      final ok = c.canAbort
          ? await _confirm('Leave game?', 'The game will be aborted.', 'Leave')
          : await _confirm('Leave game?',
              'Leaving now counts as resigning the game.', 'Resign & leave');
      if (!ok) return;
    }
    _detach();
    _leaving = true;
    unawaited(c.leave());
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _resign() async {
    if (await _confirm('Resign?', 'Do you really want to resign?', 'Resign')) {
      c.resign();
    }
  }

  void _showResultDialog() {
    if (!mounted || !c.isOver) return;
    final r = c.result!;
    showDialog<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) => AlertDialog(
          contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_resultTitle(r),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textBright)),
              const SizedBox(height: 6),
              Text(r.detail,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textDim)),
              const SizedBox(height: 14),
              Text(r.score,
                  style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textBright)),
              const SizedBox(height: 18),
              if (!c.opponentLeft)
                PrimaryButton(
                  big: false,
                  label: c.rematchByMe ? 'Rematch offer sentâ€¦' : 'Rematch',
                  icon: Icons.replay,
                  onPressed: c.rematchByMe
                      ? null
                      : () {
                          c.offerRematch();
                        },
                ),
              if (c.rematchByOpponent && !c.rematchByMe)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Your opponent wants a rematch!',
                      style: TextStyle(color: AppColors.gold)),
                ),
              const SizedBox(height: 8),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('View board'),
            ),
          ],
        ),
      ),
    );
    // Close the dialog automatically when a new game starts.
    void closeOnNewGame() {
      if (!c.isOver) {
        c.removeListener(closeOnNewGame);
        if (mounted) Navigator.of(context).popUntil((r) => r is! DialogRoute);
      }
    }

    c.addListener(closeOnNewGame);
  }

  String _resultTitle(GameResult r) {
    if (r.reason == EndReason.aborted) return 'Game aborted';
    if (r.winner == null) return 'Draw';
    return r.winner == c.myColor ? 'You won!' : 'You lost';
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        c.stepBack();
      case LogicalKeyboardKey.arrowRight:
        c.stepForward();
      case LogicalKeyboardKey.arrowUp:
        c.viewPly(0);
      case LogicalKeyboardKey.arrowDown:
        c.viewPly(null);
      case LogicalKeyboardKey.keyF:
        setState(() => _flipped = !_flipped);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: c.hasGame ? _game() : _waiting(),
      ),
    );
  }

  Widget _waiting() => Scaffold(
        appBar: AppBar(title: const Text('Connecting')),
        body: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Connected. Waiting for the host to startâ€¦'),
            ],
          ),
        ),
      );

  Widget _game() {
    final info = c.info!;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 50,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: _leave,
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(info.label, style: const TextStyle(fontSize: 16)),
            Text(info.timeLabel,
                style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textDim,
                    fontWeight: FontWeight.w400)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Flip board',
            icon: const Icon(Icons.swap_vert),
            onPressed: () => setState(() => _flipped = !_flipped),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => showSettingsSheet(context),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= box.maxHeight * 1.15 &&
              box.maxWidth >= 640;
          return wide ? _wideLayout(box) : _narrowLayout(box);
        }),
      ),
    );
  }

  dc.Side get _bottomSide => _flipped ? c.myColor.opposite : c.myColor;

  String _nameOf(dc.Side s) => s == c.myColor ? c.myName : c.opponentName;

  bool _onlineOf(dc.Side s) => s == c.myColor ? true : c.connected;

  Widget _board(double size) {
    final pos = c.shownPosition;
    final s = AppSettings.instance;
    final interactive = !c.isOver && c.isLive && c.connected;
    return cg.Board(
      size: size,
      settings: s.boardSettings(),
      data: cg.BoardData(
        interactableSide: interactive
            ? (c.myColor == dc.Side.white
                ? cg.InteractableSide.white
                : cg.InteractableSide.black)
            : cg.InteractableSide.none,
        orientation: cgSide(_bottomSide),
        fen: pos.fen,
        sideToMove: cgSide(pos.turn),
        lastMove: c.shownLastMove,
        validMoves: c.validMoves,
        isCheck: pos.isCheck,
        premove: c.premove,
      ),
      onMove: (move, {isDrop, isPremove}) => c.playUserMove(move),
      onPremove: s.premoves ? c.setPremove : null,
    );
  }

  // ------------------------------------------------------------ narrow/phone
  Widget _narrowLayout(BoxConstraints box) {
    const reserved = 38 + 2 * 52 + 56 + 8;
    final boardSize = min(box.maxWidth, max(200.0, box.maxHeight - reserved));
    final top = _bottomSide.opposite;
    return Column(
      children: [
        MoveStrip(controller: c),
        PlayerBar(
            controller: c,
            side: top,
            name: _nameOf(top),
            online: _onlineOf(top)),
        _board(boardSize),
        PlayerBar(
            controller: c,
            side: _bottomSide,
            name: _nameOf(_bottomSide),
            online: _onlineOf(_bottomSide)),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Column(children: _banners()),
          ),
        ),
        _bottomBar(),
      ],
    );
  }

  Widget _bottomBar() {
    return Container(
      color: AppColors.surface,
      height: 56,
      child: Row(
        children: [
          _barButton(Icons.menu, 'Menu', _openMenu),
          if (c.isOver)
            _barButton(Icons.replay, 'Rematch',
                c.opponentLeft || c.rematchByMe ? null : c.offerRematch)
          else if (c.canAbort)
            _barButton(Icons.close, 'Abort', c.abort)
          else ...[
            _barButton(Icons.handshake_outlined, 'Offer draw',
                c.drawOfferedByMe ? null : c.offerDraw),
            _barButton(Icons.flag_outlined, 'Resign', _resign),
          ],
          _barButton(Icons.chevron_left, 'Previous move',
              c.positions.length > 1 && (c.viewIndex ?? 1) > 0
                  ? c.stepBack
                  : null),
          _barButton(Icons.chevron_right, 'Next move',
              c.isLive ? null : c.stepForward),
        ],
      ),
    );
  }

  Widget _barButton(IconData icon, String tooltip, VoidCallback? onTap) {
    return Expanded(
      child: IconButton(
        tooltip: tooltip,
        iconSize: 28,
        color: AppColors.textBright,
        disabledColor: AppColors.border,
        icon: Icon(icon),
        onPressed: onTap,
      ),
    );
  }

  void _openMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.swap_vert),
              title: const Text('Flip board'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _flipped = !_flipped);
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Board & sound settings'),
              onTap: () {
                Navigator.pop(ctx);
                showSettingsSheet(context);
              },
            ),
            if (c.canClaimVictory)
              ListTile(
                leading: const Icon(Icons.emoji_events_outlined),
                title: const Text('Claim victory'),
                onTap: () {
                  Navigator.pop(ctx);
                  c.claimVictory();
                },
              ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Leave game'),
              onTap: () {
                Navigator.pop(ctx);
                _leave();
              },
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- wide/PC
  Widget _wideLayout(BoxConstraints box) {
    const panelWidth = 360.0;
    final boardSize =
        max(240.0, min(box.maxHeight - 24, box.maxWidth - panelWidth - 48));
    final top = _bottomSide.opposite;
    final unlimited = c.info!.unlimited;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: _board(boardSize),
          ),
          SizedBox(
            width: panelWidth,
            height: boardSize,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!unlimited)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ClockView(controller: c, side: top, large: true),
                  ),
                const SizedBox(height: 6),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        PlayerBar(
                            controller: c,
                            side: top,
                            name: _nameOf(top),
                            online: _onlineOf(top),
                            showClock: false),
                        const Divider(height: 1),
                        Expanded(child: MoveTable(controller: c)),
                        const Divider(height: 1),
                        _wideNavRow(),
                        ..._banners().map((b) => Padding(
                              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                              child: b,
                            )),
                        const Divider(height: 1),
                        _wideActionRow(),
                        const Divider(height: 1),
                        PlayerBar(
                            controller: c,
                            side: _bottomSide,
                            name: _nameOf(_bottomSide),
                            online: _onlineOf(_bottomSide),
                            showClock: false),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                if (!unlimited)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ClockView(
                        controller: c, side: _bottomSide, large: true),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }

  Widget _wideNavRow() {
    Widget b(IconData i, String tip, VoidCallback? f) => Expanded(
          child: IconButton(
            tooltip: tip,
            icon: Icon(i),
            color: AppColors.textBright,
            disabledColor: AppColors.border,
            onPressed: f,
          ),
        );
    final atStart = (c.viewIndex ?? c.positions.length - 1) == 0;
    return Row(
      children: [
        b(Icons.first_page, 'First (â†‘)', atStart ? null : () => c.viewPly(0)),
        b(Icons.chevron_left, 'Previous (â†)', atStart ? null : c.stepBack),
        b(Icons.chevron_right, 'Next (â†’)', c.isLive ? null : c.stepForward),
        b(Icons.last_page, 'Last (â†“)', c.isLive ? null : () => c.viewPly(null)),
      ],
    );
  }

  Widget _wideActionRow() {
    final children = <Widget>[];
    Widget act(IconData i, String label, VoidCallback? f) => Expanded(
          child: TextButton.icon(
            onPressed: f,
            icon: Icon(i, size: 20),
            label: Text(label),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textBright,
              disabledForegroundColor: AppColors.border,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        );
    if (c.isOver) {
      children.addAll([
        act(Icons.replay, c.rematchByMe ? 'Offer sent' : 'Rematch',
            c.opponentLeft || c.rematchByMe ? null : c.offerRematch),
        act(Icons.logout, 'Leave', _leave),
      ]);
    } else if (c.canAbort) {
      children.addAll([
        act(Icons.close, 'Abort', c.abort),
      ]);
    } else {
      children.addAll([
        act(Icons.handshake_outlined, 'Draw',
            c.drawOfferedByMe ? null : c.offerDraw),
        act(Icons.flag_outlined, 'Resign', _resign),
      ]);
      if (c.canClaimVictory) {
        children.add(act(Icons.emoji_events_outlined, 'Claim win',
            c.claimVictory));
      }
    }
    return Row(children: children);
  }

  // ---------------------------------------------------------------- banners
  List<Widget> _banners() {
    final out = <Widget>[];
    if (!c.connected && !c.opponentLeft) {
      final secs = c.disconnectedSince == null
          ? 0
          : DateTime.now().difference(c.disconnectedSince!).inSeconds;
      out.add(_Banner(
        color: AppColors.gold,
        icon: Icons.wifi_off,
        text: c.isHost
            ? '${c.opponentName} disconnected ($secs s). Waiting for them to reconnectâ€¦'
            : 'Connection to the host lost ($secs s). Reconnectingâ€¦',
        actions: [
          if (c.canClaimVictory)
            TextButton(
                onPressed: c.claimVictory, child: const Text('Claim victory')),
        ],
      ));
    }
    if (c.drawOfferedByOpponent && !c.isOver) {
      out.add(_Banner(
        color: AppColors.blue,
        icon: Icons.handshake_outlined,
        text: '${c.opponentName} offers a draw',
        actions: [
          TextButton(onPressed: c.acceptDraw, child: const Text('Accept')),
          TextButton(onPressed: c.declineDraw, child: const Text('Decline')),
        ],
      ));
    } else if (c.drawOfferedByMe && !c.isOver) {
      out.add(const _Banner(
          color: AppColors.textDim,
          icon: Icons.handshake_outlined,
          text: 'Draw offer sent'));
    }
    if (c.isOver) {
      final r = c.result!;
      out.add(_Banner(
        color: AppColors.textBright,
        icon: Icons.emoji_events_outlined,
        text: '${r.score}  â€¢  ${r.detail}',
      ));
      if (c.opponentLeft) {
        out.add(_Banner(
            color: AppColors.textDim,
            icon: Icons.person_off_outlined,
            text: '${c.opponentName} left the game'));
      } else if (c.rematchByOpponent && !c.rematchByMe) {
        out.add(_Banner(
          color: AppColors.green,
          icon: Icons.replay,
          text: '${c.opponentName} wants a rematch',
          actions: [
            TextButton(
                onPressed: c.offerRematch, child: const Text('Accept')),
            TextButton(
                onPressed: c.declineRematch, child: const Text('Decline')),
          ],
        ));
      } else if (c.rematchByMe) {
        out.add(const _Banner(
            color: AppColors.textDim,
            icon: Icons.replay,
            text: 'Rematch offer sent'));
      }
    } else {
      if (c.info!.oddsText != null && c.moves.length < 2) {
        out.add(_Banner(
            color: AppColors.textDim,
            icon: Icons.balance,
            text: c.info!.oddsText!));
      }
      if (c.info!.isChess960Like && c.moves.length < 8) {
        out.add(const _Banner(
            color: AppColors.textDim,
            icon: Icons.info_outline,
            text: 'To castle, move your king onto the rook.'));
      }
      if (c.canAbort && c.moves.isEmpty) {
        out.add(_Banner(
            color: AppColors.textDim,
            icon: Icons.timer_outlined,
            text: c.info!.unlimited
                ? 'You play ${sideName(c.myColor)}.'
                : 'You play ${sideName(c.myColor)}. Clocks start after each side\'s first move.'));
      }
    }
    if (!c.isLive) {
      out.add(_Banner(
        color: AppColors.blue,
        icon: Icons.history,
        text: 'Viewing an earlier move',
        actions: [
          TextButton(
              onPressed: () => c.viewPly(null),
              child: const Text('Back to game')),
        ],
      ));
    }
    return out;
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.color,
    required this.icon,
    required this.text,
    this.actions = const [],
  });
  final Color color;
  final IconData icon;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(color: AppColors.textBright)),
          ),
          ...actions,
        ],
      ),
    );
  }
}
