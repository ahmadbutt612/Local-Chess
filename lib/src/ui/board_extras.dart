import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Colours shared by the game and analysis boards.
const kPremoveHighlight = Color(0x80c0392b); // queued premove squares (red)
const kUserArrowColor = Color(0xc8ffa500); // right-click arrows (orange)
const kUserCircleColor = Color(0xc8e8503a); // right-click circles (red)
const kEngineBestColor = Color(0xc0157ed6); // engine's best move (blue)
const kEngineOtherColor = Color(0x70157ed6); // other engine lines
const kThreatColor = Color(0xb0d23c3c); // opponent's threat (red)

/// How a move is shown on the board: castling (stored as king takes rook)
/// is shown as the king's destination square, like lichess and chess.com.
cg.Move displayMoveOf(dc.Position before, dc.NormalMove move) {
  final piece = before.board.pieceAt(move.from);
  final target = before.board.pieceAt(move.to);
  if (piece?.role == dc.Role.king &&
      target?.role == dc.Role.rook &&
      target?.color == piece?.color) {
    final file = move.to.file > move.from.file ? 6 : 2;
    return cg.Move(
        from: move.from.name, to: dc.Square(file + move.from.rank * 8).name);
  }
  return cg.Move(
    from: move.from.name,
    to: move.to.name,
    promotion: move.promotion == null
        ? null
        : cg.Role.values.byName(move.promotion!.name),
  );
}

/// Square id ("e4") -> (x, y) cell for the given orientation.
(int, int) _cell(String square, cg.Side orientation) {
  final file = square.codeUnitAt(0) - 97;
  final rank = square.codeUnitAt(1) - 49;
  return orientation == cg.Side.white ? (file, 7 - rank) : (7 - file, rank);
}

/// A board background with extra coloured squares, drawn under the pieces.
class _HighlightedBackground extends cg.Background {
  _HighlightedBackground({
    required this.base,
    required this.squares,
    required this.boardOrientation,
  }) : super(
          lightSquare: base.lightSquare,
          darkSquare: base.darkSquare,
          coordinates: base.coordinates,
          orientation: base.orientation,
        );

  final cg.Background base;
  final Map<String, Color> squares;
  final cg.Side boardOrientation;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = box.maxWidth / 8;
      return Stack(
        children: [
          Positioned.fill(child: base),
          for (final e in squares.entries)
            Builder(builder: (_) {
              final (x, y) = _cell(e.key, boardOrientation);
              return Positioned(
                left: x * size,
                top: y * size,
                width: size,
                height: size,
                child: IgnorePointer(child: ColoredBox(color: e.value)),
              );
            }),
        ],
      );
    });
  }
}

/// [settings] with [squares] tinted (e.g. queued premoves).
cg.BoardSettings withSquareHighlights(cg.BoardSettings settings,
    Map<String, Color> squares, cg.Side orientation) {
  if (squares.isEmpty) return settings;
  final c = settings.colorScheme;
  cg.Background wrap(cg.Background b) => _HighlightedBackground(
      base: b, squares: squares, boardOrientation: orientation);
  return settings.copyWith(
    colorScheme: cg.BoardColorScheme(
      lightSquare: c.lightSquare,
      darkSquare: c.darkSquare,
      background: wrap(c.background),
      whiteCoordBackground: wrap(c.whiteCoordBackground),
      blackCoordBackground: wrap(c.blackCoordBackground),
      lastMove: c.lastMove,
      selected: c.selected,
      validMoves: c.validMoves,
      validPremoves: c.validPremoves,
    ),
  );
}

/// A board background whose colours fade out while [faded] is true. Only the
/// squares change; pieces, highlights and arrows keep their colours.
class FadingBackground extends cg.Background {
  FadingBackground({
    super.key,
    required this.base,
    required this.faded,
    required this.duration,
  }) : super(
          lightSquare: base.lightSquare,
          darkSquare: base.darkSquare,
          coordinates: base.coordinates,
          orientation: base.orientation,
        );

  final cg.Background base;
  final bool faded;
  final Duration duration;

  /// Takes out most of the colour and some contrast (so that the grey boards
  /// change visibly too). [t] goes from 0 (normal) to 1 (faded).
  static ColorFilter _filter(double t) {
    final sat = 1 - 0.7 * t;
    final mix = 1 - 0.3 * t; // the rest is blended with a neutral grey
    final add = 150 * (1 - mix);
    const r = 0.2126, g = 0.7152, b = 0.0722;
    double k(double lum, bool own) =>
        mix * (lum * (1 - sat) + (own ? sat : 0));
    return ColorFilter.matrix([
      k(r, true), k(g, false), k(b, false), 0, add, //
      k(r, false), k(g, true), k(b, false), 0, add, //
      k(r, false), k(g, false), k(b, true), 0, add, //
      0, 0, 0, 1, 0,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: faded ? 1.0 : 0.0),
      duration: duration,
      child: base,
      builder: (_, t, child) =>
          ColorFiltered(colorFilter: _filter(t), child: child),
    );
  }
}

/// [settings] with a board that fades its colours while [faded] is true
/// (analysing a line that wasn't played in the game).
cg.BoardSettings withFade(cg.BoardSettings settings, bool faded) {
  final c = settings.colorScheme;
  cg.Background wrap(cg.Background b) => FadingBackground(
      base: b, faded: faded, duration: settings.animationDuration);
  return settings.copyWith(
    colorScheme: cg.BoardColorScheme(
      lightSquare: c.lightSquare,
      darkSquare: c.darkSquare,
      background: wrap(c.background),
      whiteCoordBackground: wrap(c.whiteCoordBackground),
      blackCoordBackground: wrap(c.blackCoordBackground),
      lastMove: c.lastMove,
      selected: c.selected,
      validMoves: c.validMoves,
      validPremoves: c.validPremoves,
    ),
  );
}

/// Arrows and circles the player draws (right-click drag on PC, or the
/// two-finger gesture of the board on phones), like on chess.com.
class UserShapes extends ChangeNotifier {
  ISet<cg.Shape> _shapes = const ISetConst({});
  ISet<cg.Shape> get shapes => _shapes;

  /// Adds the shape, or removes it if the same one is already drawn.
  void toggle(cg.Shape shape) {
    final (orig, dest) = switch (shape) {
      cg.Arrow(:final orig, :final dest) => (orig, dest),
      cg.Circle(:final orig) => (orig, orig),
      cg.PieceShape(:final orig) => (orig, orig),
    };
    cg.Shape? same;
    for (final s in _shapes) {
      final (o, d) = switch (s) {
        cg.Arrow(:final orig, :final dest) => (orig, dest),
        cg.Circle(:final orig) => (orig, orig),
        cg.PieceShape(:final orig) => (orig, orig),
      };
      if (o == orig && d == dest) same = s;
    }
    _shapes = same != null ? _shapes.remove(same) : _shapes.add(shape);
    notifyListeners();
  }

  void clear() {
    if (_shapes.isEmpty) return;
    _shapes = const ISetConst({});
    notifyListeners();
  }

  cg.DrawShapeOptions get drawOptions => cg.DrawShapeOptions(
        enable: true,
        newShapeColor: kUserArrowColor,
        onCompleteShape: (s) => toggle(switch (s) {
          cg.Arrow(:final orig, :final dest) =>
            cg.Arrow(color: kUserArrowColor, orig: orig, dest: dest),
          cg.Circle(:final orig) => cg.Circle(color: kUserCircleColor, orig: orig),
          _ => s,
        }),
        onClearShapes: clear,
      );
}

/// Adds mouse right-click drawing to a board: right-drag draws an arrow,
/// right-click marks a square, a left click clears them. [onRightClick] is
/// called first on every right press (e.g. to cancel premoves); return true
/// from it to stop the drawing.
class RightClickShapes extends StatefulWidget {
  const RightClickShapes({
    super.key,
    required this.size,
    required this.orientation,
    required this.shapes,
    required this.child,
    this.onRightClick,
  });

  final double size;
  final cg.Side orientation;
  final UserShapes shapes;
  final Widget child;
  final bool Function()? onRightClick;

  @override
  State<RightClickShapes> createState() => _RightClickShapesState();
}

class _RightClickShapesState extends State<RightClickShapes> {
  String? _origin;

  String? _squareAt(Offset p) {
    final cell = widget.size / 8;
    final x = (p.dx / cell).floor(), y = (p.dy / cell).floor();
    if (x < 0 || x > 7 || y < 0 || y > 7) return null;
    final file = widget.orientation == cg.Side.white ? x : 7 - x;
    final rank = widget.orientation == cg.Side.white ? 7 - y : y;
    return '${String.fromCharCode(97 + file)}${rank + 1}';
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (e.kind != PointerDeviceKind.mouse) return;
        if (e.buttons & kSecondaryMouseButton != 0) {
          if (widget.onRightClick?.call() == true) return;
          _origin = _squareAt(e.localPosition);
        } else if (e.buttons & kPrimaryMouseButton != 0) {
          widget.shapes.clear();
        }
      },
      onPointerUp: (e) {
        final origin = _origin;
        _origin = null;
        if (origin == null) return;
        final dest = _squareAt(e.localPosition);
        if (dest == null) return;
        widget.shapes.toggle(dest == origin
            ? cg.Circle(color: kUserCircleColor, orig: origin)
            : cg.Arrow(color: kUserArrowColor, orig: origin, dest: dest));
      },
      onPointerCancel: (_) => _origin = null,
      child: widget.child,
    );
  }
}
