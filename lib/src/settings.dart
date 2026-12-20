import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:chessground/chessground.dart';
import 'package:flutter/material.dart';

import 'models.dart';
import 'platform.dart';
import 'premove.dart';

/// Board colour themes. "Green" mirrors the familiar chess.com board,
/// "Brown" is lichess' default.
enum BoardTheme {
  brown('Brown'),
  green('Green'),
  blue('Blue'),
  grey('Grey'),
  wood('Wood'),
  marble('Marble'),
  purple('Purple'),
  olive('Olive');

  const BoardTheme(this.label);
  final String label;

  BoardColorScheme get scheme => switch (this) {
        BoardTheme.brown => BoardColorScheme.brown,
        BoardTheme.green => chessComGreen,
        BoardTheme.blue => BoardColorScheme.blue,
        BoardTheme.grey => BoardColorScheme.grey,
        BoardTheme.wood => BoardColorScheme.wood,
        BoardTheme.marble => BoardColorScheme.marble,
        BoardTheme.purple => BoardColorScheme.purpleDiag,
        BoardTheme.olive => BoardColorScheme.olive,
      };
}

const _greenLight = Color(0xffebecd0);
const _greenDark = Color(0xff739552);

const chessComGreen = BoardColorScheme(
  lightSquare: _greenLight,
  darkSquare: _greenDark,
  background: SolidColorBackground(
      lightSquare: _greenLight, darkSquare: _greenDark),
  whiteCoordBackground: SolidColorBackground(
      lightSquare: _greenLight, darkSquare: _greenDark, coordinates: true),
  blackCoordBackground: SolidColorBackground(
      lightSquare: _greenLight,
      darkSquare: _greenDark,
      coordinates: true,
      orientation: Side.black),
  lastMove: HighlightDetails(solidColor: Color(0x99f5f682)),
  selected: HighlightDetails(solidColor: Color(0x99f5f682)),
  validMoves: Color(0x30000000),
  validPremoves: Color(0x50ba3c3c),
);

const pieceSetChoices = [
  PieceSet.cburnett,
  PieceSet.merida,
  PieceSet.alpha,
  PieceSet.california,
  PieceSet.cardinal,
  PieceSet.maestro,
  PieceSet.staunty,
  PieceSet.tatiana,
  PieceSet.companion,
  PieceSet.fresca,
  PieceSet.gioco,
  PieceSet.leipzig,
  PieceSet.chessnut,
  PieceSet.pixel,
];

class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  String playerName = 'Player';
  String clientId = '';
  BoardTheme boardTheme = BoardTheme.green;
  PieceSet pieceSet = PieceSet.cburnett;
  bool sounds = true;
  bool showLegalMoves = true;
  bool coordinates = true;
  PremoveMode premoveMode = PremoveMode.multiple;
  bool autoQueen = false;
  bool animations = true;
  String lastJoinIp = '';
  GameSetup lastSetup = GameSetup();

  // ---- pass and play ----
  GameSetup lastLocalSetup = GameSetup(colorChoice: ColorChoice.white);
  String passWhiteName = '';
  String passBlackName = '';

  /// Turn the board after each move so the player to move is at the bottom.
  bool passAutoFlip = true;

  // ---- chess clock (stored as JSON, see chess_clock.dart) ----
  Map<String, dynamic>? chessClock;

  /// Host only people with the QR code / join code (not announced).
  bool hostPrivate = false;

  // ---- analysis board ----
  bool engineOn = true;
  int engineLines = 3; // 1..5
  int engineDepth = 25; // 0 = no limit
  int engineThreads = 0; // 0 = automatic
  int engineHashMb = 0; // 0 = automatic
  bool showEvalBar = true;
  bool showEngineArrows = true;
  bool showEngineLines = true;
  bool showThreats = false;

  File? _file;

  Future<void> load() async {
    try {
      final dir = await NativeBridge.instance.dataDir();
      _file = File('${dir.path}${Platform.pathSeparator}settings.json');
      if (_file!.existsSync()) {
        final j = jsonDecode(_file!.readAsStringSync()) as Map<String, dynamic>;
        playerName = j['name'] as String? ?? playerName;
        clientId = j['clientId'] as String? ?? '';
        boardTheme = BoardTheme.values.asNameMap()[j['board']] ?? boardTheme;
        pieceSet = PieceSet.values.asNameMap()[j['pieces']] ?? pieceSet;
        sounds = j['sounds'] as bool? ?? sounds;
        showLegalMoves = j['legal'] as bool? ?? showLegalMoves;
        coordinates = j['coords'] as bool? ?? coordinates;
        premoveMode = PremoveMode.values.asNameMap()[j['premoveMode']] ??
            (j['premoves'] == false ? PremoveMode.off : premoveMode);
        hostPrivate = j['hostPrivate'] as bool? ?? hostPrivate;
        engineOn = j['engineOn'] as bool? ?? engineOn;
        engineLines = ((j['engineLines'] as num?)?.toInt() ?? engineLines).clamp(1, 5);
        engineDepth = (j['engineDepth'] as num?)?.toInt() ?? engineDepth;
        engineThreads = (j['engineThreads'] as num?)?.toInt() ?? engineThreads;
        engineHashMb = (j['engineHash'] as num?)?.toInt() ?? engineHashMb;
        showEvalBar = j['evalBar'] as bool? ?? showEvalBar;
        showEngineArrows = j['engineArrows'] as bool? ?? showEngineArrows;
        showEngineLines = j['engineLinesShown'] as bool? ?? showEngineLines;
        showThreats = j['threats'] as bool? ?? showThreats;
        autoQueen = j['autoQueen'] as bool? ?? autoQueen;
        animations = j['anim'] as bool? ?? animations;
        lastJoinIp = j['lastIp'] as String? ?? '';
        passWhiteName = j['passW'] as String? ?? '';
        passBlackName = j['passB'] as String? ?? '';
        passAutoFlip = j['passFlip'] as bool? ?? passAutoFlip;
        if (j['clock'] is Map<String, dynamic>) {
          chessClock = j['clock'] as Map<String, dynamic>;
        }
        if (j['localSetup'] is Map<String, dynamic>) {
          try {
            lastLocalSetup =
                GameSetup.fromJson(j['localSetup'] as Map<String, dynamic>);
          } catch (_) {}
        }
        if (j['setup'] is Map<String, dynamic>) {
          try {
            lastSetup = GameSetup.fromJson(j['setup'] as Map<String, dynamic>);
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('Settings load failed: $e');
    }
    if (clientId.isEmpty) {
      final r = Random();
      clientId = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
      save();
    }
    NativeBridge.instance.soundsEnabled = sounds;
  }

  void save() {
    NativeBridge.instance.soundsEnabled = sounds;
    notifyListeners();
    try {
      _file?.writeAsStringSync(jsonEncode({
        'name': playerName,
        'clientId': clientId,
        'board': boardTheme.name,
        'pieces': pieceSet.name,
        'sounds': sounds,
        'legal': showLegalMoves,
        'coords': coordinates,
        'premoves': premoveMode != PremoveMode.off,
        'premoveMode': premoveMode.name,
        'hostPrivate': hostPrivate,
        'engineOn': engineOn,
        'engineLines': engineLines,
        'engineDepth': engineDepth,
        'engineThreads': engineThreads,
        'engineHash': engineHashMb,
        'evalBar': showEvalBar,
        'engineArrows': showEngineArrows,
        'engineLinesShown': showEngineLines,
        'threats': showThreats,
        'autoQueen': autoQueen,
        'anim': animations,
        'lastIp': lastJoinIp,
        'setup': lastSetup.toJson(),
        'localSetup': lastLocalSetup.toJson(),
        'passW': passWhiteName,
        'passB': passBlackName,
        'passFlip': passAutoFlip,
        if (chessClock != null) 'clock': chessClock,
      }));
    } catch (e) {
      debugPrint('Settings save failed: $e');
    }
  }

  BoardSettings boardSettings() => BoardSettings(
        colorScheme: boardTheme.scheme,
        pieceAssets: pieceSet.assets,
        enableCoordinates: coordinates,
        showValidMoves: showLegalMoves,
        autoQueenPromotion: autoQueen,
        animationDuration: animations
            ? const Duration(milliseconds: 200)
            : Duration.zero,
      );
}
