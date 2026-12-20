import 'dart:math';

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../settings.dart';
import 'theme.dart';
import 'widgets.dart';

/// Lichess-style board editor: pick a piece (or the eraser) and tap squares.
/// Returns the chosen FEN.
class BoardEditorScreen extends StatefulWidget {
  const BoardEditorScreen({super.key, required this.initialFen});
  final String initialFen;

  @override
  State<BoardEditorScreen> createState() => _BoardEditorScreenState();
}

class _BoardEditorScreenState extends State<BoardEditorScreen> {
  late dc.Board _board;
  String _turn = 'w';
  bool _castling = true;
  bool _flipped = false;
  dc.Piece? _tool = const dc.Piece(color: dc.Side.white, role: dc.Role.pawn);
  bool _eraser = false;
  final _fenCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadFen(widget.initialFen);
  }

  void _loadFen(String fen) {
    final parts = fen.trim().split(RegExp(r'\s+'));
    try {
      _board = dc.Board.parseFen(parts[0]);
      _turn = parts.length > 1 && parts[1] == 'b' ? 'b' : 'w';
      _castling = parts.length < 3 || parts[2] != '-';
    } catch (_) {
      _board = dc.Board.standard;
      _turn = 'w';
    }
    _fenCtrl.text = _fen;
  }

  String get _fen => withAutoCastling(_board.fen, _turn, castling: _castling);

  void _changed() {
    _fenCtrl.text = _fen;
    setState(() {});
  }

  void _tapSquare(dc.Square sq) {
    final existing = _board.pieceAt(sq);
    if (_eraser || _tool == null) {
      _board = _board.removePieceAt(sq);
    } else if (existing != null &&
        existing.color == _tool!.color &&
        existing.role == _tool!.role) {
      _board = _board.removePieceAt(sq); // tap again to remove
    } else {
      _board = _board.setPieceAt(sq, _tool!);
    }
    _changed();
  }

  @override
  void dispose() {
    _fenCtrl.dispose();
    super.dispose();
  }

  Widget _palette(dc.Side color, double size) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final role in [
          dc.Role.king,
          dc.Role.queen,
          dc.Role.rook,
          dc.Role.bishop,
          dc.Role.knight,
          dc.Role.pawn,
        ])
          _PaletteButton(
            size: size,
            selected: !_eraser && _tool?.color == color && _tool?.role == role,
            onTap: () => setState(() {
              _eraser = false;
              _tool = dc.Piece(color: color, role: role);
            }),
            child: Image(image: pieceImage(color, role)),
          ),
        _PaletteButton(
          size: size,
          selected: _eraser && color == dc.Side.black,
          onTap: () {
            if (color == dc.Side.black) setState(() => _eraser = true);
          },
          child: color == dc.Side.black
              ? const Icon(Icons.delete_outline, color: AppColors.textBright)
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = validateFen(_fen);
    final s = AppSettings.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit starting position'),
        actions: [
          IconButton(
            tooltip: 'Flip board',
            icon: const Icon(Icons.swap_vert),
            onPressed: () => setState(() => _flipped = !_flipped),
          ),
        ],
      ),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth > box.maxHeight * 1.1 && box.maxWidth > 700;
        final boardSize = wide
            ? min(box.maxHeight - 140, box.maxWidth - 400)
            : min(box.maxWidth - 16, box.maxHeight * 0.55);
        final paletteSize = min(52.0, (boardSize) / 7.5);
        final orientation = _flipped ? cg.Side.black : cg.Side.white;
        final board = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _palette(_flipped ? dc.Side.white : dc.Side.black, paletteSize),
            const SizedBox(height: 6),
            GestureDetector(
              onTapDown: (d) {
                final sq = boardSize / 8;
                var x = (d.localPosition.dx / sq).floor();
                var y = 7 - (d.localPosition.dy / sq).floor();
                if (_flipped) {
                  x = 7 - x;
                  y = 7 - y;
                }
                if (x < 0 || x > 7 || y < 0 || y > 7) return;
                _tapSquare(dc.Square(x + y * 8));
              },
              child: AbsorbPointer(
                child: cg.Board(
                  size: boardSize,
                  settings: cg.BoardSettings(
                    colorScheme: s.boardTheme.scheme,
                    pieceAssets: s.pieceSet.assets,
                    enableCoordinates: true,
                    animationDuration: Duration.zero,
                  ),
                  data: cg.BoardData(
                    interactableSide: cg.InteractableSide.none,
                    orientation: orientation,
                    fen: _board.fen,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            _palette(_flipped ? dc.Side.black : dc.Side.white, paletteSize),
          ],
        );
        final controls = _controls(error);
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.all(12), child: board),
              Expanded(
                  child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16), child: controls)),
            ],
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              board,
              Padding(padding: const EdgeInsets.all(16), child: controls),
            ],
          ),
        );
      }),
    );
  }

  Widget _controls(String? error) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pick a piece, then tap squares to place it. Tap a piece again (or use the bin) to remove it. Use this for any material odds you like.',
          style: TextStyle(color: AppColors.textDim),
        ),
        const SectionTitle('Side to move'),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'w', label: Text('White to play')),
            ButtonSegment(value: 'b', label: Text('Black to play')),
          ],
          selected: {_turn},
          onSelectionChanged: (v) {
            _turn = v.first;
            _changed();
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Allow castling',
              style: TextStyle(color: AppColors.textBright)),
          subtitle: const Text(
              'Kings and rooks still on their first rank may castle'),
          value: _castling,
          onChanged: (v) {
            _castling = v;
            _changed();
          },
        ),
        const SectionTitle('Quick setups'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.restart_alt),
              label: const Text('Starting position'),
              onPressed: () {
                _loadFen(kStandardFen);
                setState(() {});
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.casino_outlined),
              label: const Text('Random Freestyle'),
              onPressed: () {
                _loadFen(chess960Fen(Random().nextInt(960)));
                setState(() {});
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.clear_all),
              label: const Text('Clear board'),
              onPressed: () {
                _board = dc.Board.empty;
                _changed();
              },
            ),
          ],
        ),
        const SectionTitle('FEN'),
        TextField(
          controller: _fenCtrl,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: InputDecoration(
            suffixIcon: IconButton(
              tooltip: 'Copy',
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: _fenCtrl.text)),
            ),
          ),
          onSubmitted: (v) {
            _loadFen(v);
            setState(() {});
          },
        ),
        const SizedBox(height: 4),
        const Text('Paste a FEN and press Enter to load it.',
            style: TextStyle(color: AppColors.textDim, fontSize: 12)),
        const SizedBox(height: 16),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                const Icon(Icons.error_outline, color: AppColors.red),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(error,
                        style: const TextStyle(color: AppColors.red))),
              ],
            ),
          ),
        PrimaryButton(
          label: 'Use this position',
          big: false,
          onPressed: error == null ? () => Navigator.pop(context, _fen) : null,
        ),
      ],
    );
  }
}

class _PaletteButton extends StatelessWidget {
  const _PaletteButton({
    required this.size,
    required this.selected,
    required this.onTap,
    required this.child,
  });
  final double size;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: size,
          height: size,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: selected ? AppColors.green.withValues(alpha: 0.35) : null,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: selected ? AppColors.green : Colors.transparent,
                width: 2),
          ),
          child: child,
        ),
      ),
    );
  }
}
