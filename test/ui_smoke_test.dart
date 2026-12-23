import 'dart:io';
import 'dart:ui' as ui;

import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dartchess/dartchess.dart' as dc;
import 'package:local_chess/src/game_controller.dart';
import 'package:local_chess/src/library/game_record.dart';
import 'package:local_chess/src/library/game_store.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/net/guest.dart';
import 'package:local_chess/src/net/host.dart';
import 'package:local_chess/src/pgn.dart';
import 'package:local_chess/src/premove.dart';
import 'package:local_chess/src/settings.dart';
import 'package:local_chess/src/ui/analysis_screen.dart';
import 'package:local_chess/src/ui/board_editor.dart';
import 'package:local_chess/src/ui/board_extras.dart';
import 'package:local_chess/src/ui/chess_clock_screen.dart';
import 'package:local_chess/src/ui/game_screen.dart';
import 'package:local_chess/src/ui/home_screen.dart';
import 'package:local_chess/src/ui/host_setup_screen.dart';
import 'package:local_chess/src/ui/join_screen.dart';
import 'package:local_chess/src/ui/library_screen.dart';
import 'package:local_chess/src/ui/lobby_screen.dart';
import 'package:local_chess/src/ui/theme.dart';

const sizes = {
  'phone': Size(400, 860),
  'small_phone': Size(360, 690),
  'tablet_land': Size(1180, 820),
  'laptop': Size(1366, 768),
};

final _shotDir = Platform.environment['SHOT_DIR'];

Future<void> setSize(WidgetTester t, Size s) async {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
}

final _shotKey = GlobalKey();
Widget app(Widget home) => RepaintBoundary(
    key: _shotKey, child: MaterialApp(theme: buildTheme(), home: home));

Future<void> shot(WidgetTester t, String name) async {
  if (_shotDir == null) return;
  // Let images decode (real async) and animations finish before capturing.
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final img = await b.toImage();
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_shotDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> precachePieces(WidgetTester t) async {
  await t.runAsync(() async {
    final ctx = t.element(find.byType(MaterialApp));
    for (final img in AppSettings.instance.pieceSet.assets.values) {
      await precacheImage(img, ctx);
    }
  });
}

/// A finished game with a variation, clocks and a comment, as a record.
GameRecord sampleRecord() {
  const pgn = '''
[Event "Local Chess game"]
[White "Ahmad"]
[Black "Ali"]
[Result "1-0"]
[Termination "Normal"]

1. e4 { [%clk 0:04:58] } 1... e5 { [%clk 0:04:57] } 2. Nf3 { [%clk 0:04:55] } 2... Nc6 { [%clk 0:04:52] }
3. Bc4 { [%clk 0:04:50] } 3... Nf6 { [%clk 0:04:40] } ( 3... Bc5 4. c3 ) 4. Ng5 { [%clk 0:04:44] } 4... d5
{ [%clk 0:04:30] } 5. exd5 { [%clk 0:04:40] } 5... Nxd5? { Risky. [%clk 0:04:20] } 6. Nxf7 { [%clk 0:04:35] }
6... Kxf7 7. Qf3+ Ke6 8. Nc3 1-0
''';
  final tree = importPgn(pgn).single.tree;
  return recordFromTree(tree, id: 'sample');
}

void main() {
  setUpAll(() {
    // No engine process in widget tests (test/engine_test.dart covers it).
    AppSettings.instance.engineOn = false;
    AppSettings.instance.premoveMode = PremoveMode.multiple;
  });

  for (final e in sizes.entries) {
    testWidgets('analysis, library, lobby and join render at ${e.key}', (t) async {
      await setSize(t, e.value);
      final r = sampleRecord();
      await t.pumpWidget(app(AnalysisScreen(tree: treeFromRecord(r), record: r, startAtEnd: true)));
      await precachePieces(t);
      await t.pumpAndSettle();
      expect(find.text('Ahmad vs Ali'), findsOneWidget);
      expect(find.text('Nxd5?'), findsOneWidget);
      expect(find.text('Bc5'), findsOneWidget, reason: 'variation shown');
      await shot(t, 'analysis_${e.key}');
      // Navigate: into the variation, then back to the start.
      // The board fades off the game's moves and gets its colour back on them.
      bool faded() => t
          .widget<FadingBackground>(find.byType(FadingBackground))
          .faded;
      expect(faded(), isFalse);
      await t.tap(find.text('Bc5'));
      await t.pumpAndSettle();
      expect(faded(), isTrue);
      await shot(t, 'analysis_offgame_${e.key}');
      await t.tap(find.byTooltip('Back (←)'));
      await t.pumpAndSettle();
      expect(faded(), isFalse);
      await t.tap(find.byTooltip('Start (↑)'));
      await t.pumpAndSettle();
      expect(faded(), isFalse);
      // Play a new move on the board's data model: creates a variation.
      await t.tap(find.byTooltip('Menu').first);
      await t.pumpAndSettle();
      expect(find.text('Export PGN'), findsOneWidget);
      expect(find.text('Delete game'), findsOneWidget);
      await shot(t, 'analysis_menu_${e.key}');
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();

      // My games
      await t.runAsync(() async {
        final dir = Directory.systemTemp.createTempSync('lc_ui_');
        GameStore.instance.useDirectory(dir);
        await GameStore.instance.load();
        await GameStore.instance.save(r);
        await GameStore.instance.save(GameRecord(
          id: 'b',
          date: DateTime(2026, 12, 19, 18, 5),
          white: 'Ali',
          black: 'Ahmad',
          startFen: kStandardFen,
          moves: ['d2d4', 'd7d5'],
          clocks: [null, null],
          myColor: dc.Side.black,
          whiteTime: const TimeControl(600000, 0),
          blackTime: const TimeControl(600000, 0),
          result: '1/2-1/2',
          resultText: 'Draw by agreement',
        ));
      });
      await t.pumpWidget(app(const LibraryScreen()));
      await t.pumpAndSettle();
      expect(find.text('Draw'), findsOneWidget);
      await shot(t, 'library_${e.key}');

      // Private lobby with QR code and join code.
      await t.pumpWidget(app(LobbyScreen(setup: GameSetup(), privateGame: true)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pump();
      expect(find.textContaining('Private'), findsWidgets);
      await shot(t, 'lobby_private_${e.key}');

      await t.pumpWidget(app(const JoinScreen()));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await t.pump();
      expect(find.text('Join by IP address'.toUpperCase()), findsOneWidget);
      await shot(t, 'join_${e.key}');

      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await t.pump(const Duration(seconds: 3));
      t.view.reset();
    });

    testWidgets('home + host setup + editor render at ${e.key}', (t) async {
      await setSize(t, e.value);
      await t.pumpWidget(app(const HomeScreen()));
      await precachePieces(t);
      await t.pumpAndSettle();
      await shot(t, 'home_${e.key}');

      await t.pumpWidget(app(const HostSetupScreen()));
      await t.pumpAndSettle();
      await shot(t, 'setup_${e.key}');
      // Exercise variant / odds / custom time options.
      await t.tap(find.text('Freestyle 960'));
      await t.pumpAndSettle();
      await t.tap(find.text('Custom').first);
      await t.pumpAndSettle();
      await shot(t, 'setup_custom_${e.key}');

      await t.pumpWidget(app(const BoardEditorScreen(initialFen: kStandardFen)));
      await t.pumpAndSettle();
      await shot(t, 'editor_${e.key}');
      t.view.reset();
    });

    testWidgets('pass and play + chess clock at ${e.key}', (t) async {
      await setSize(t, e.value);
      AppSettings.instance.passAutoFlip = true;
      await t.pumpWidget(app(const HostSetupScreen(local: true)));
      await precachePieces(t);
      await t.pumpAndSettle();
      expect(find.text('Pass and play'), findsOneWidget);
      expect(find.text('Who can join'), findsNothing);
      await shot(t, 'pass_setup_${e.key}');

      final c = GameController.local(
          setup: GameSetup(
              colorChoice: ColorChoice.white,
              hostTime: const TimeControl(300000, 2000),
              guestTime: const TimeControl(300000, 2000)),
          whiteName: 'Ann',
          blackName: 'Ben');
      await t.pumpWidget(app(GameScreen(controller: c)));
      await t.pump();
      for (final uci in ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4']) {
        expect(c.playUserMove(cg.Move.fromUci(uci)), isTrue);
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(milliseconds: 300));
      await shot(t, 'pass_game_${e.key}'); // Black to move: board flipped
      // Step back: clocks show the time at that move.
      c.viewPly(1);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('5:00'), findsWidgets);
      await shot(t, 'pass_history_${e.key}');
      c.viewPly(null);
      c.takeBack();
      expect(c.moves.length, 4);
      await t.pump(const Duration(milliseconds: 300));
      c.resign(); // White to move resigns
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Ben won!'), findsOneWidget);
      await shot(t, 'pass_over_${e.key}');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));

      await t.pumpWidget(app(const ChessClockScreen()));
      await t.pump();
      expect(find.text("Tap to start your opponent's clock"), findsNWidgets(2));
      await shot(t, 'clock_${e.key}');
      // Bottom (Black) taps: the top clock (White) runs.
      await t.tap(find.text('Moves: 0').last);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('White'), findsOneWidget);
      await shot(t, 'clock_running_${e.key}');
      await t.tap(find.byIcon(Icons.tune));
      await t.pumpAndSettle();
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('Clock settings'), findsOneWidget);
      await t.tap(find.text('Custom'));
      await t.pumpAndSettle();
      await shot(t, 'clock_settings_${e.key}');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      t.view.reset();
    });

    testWidgets('game screen renders and plays at ${e.key}', (t) async {
      await setSize(t, e.value);
      late GameController host, guest;
      await t.runAsync(() async {
        final setup = GameSetup(
            colorChoice: ColorChoice.white,
            hostTime: const TimeControl(300000, 3000),
            guestTime: const TimeControl(300000, 3000));
        final hl = HostLink(hostName: 'Alice', summary: setup.describe());
        await hl.start();
        host = GameController.host(hostLink: hl, setup: setup, myName: 'Alice');
        final gl = GuestLink(
            hosts: const ['127.0.0.1'], port: hl.port, name: 'Bob', clientId: 'b');
        await gl.connect();
        guest = GameController.guest(link: gl, myName: 'Bob');
        while (!host.hasGame || !guest.hasGame) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await t.pumpWidget(app(GameScreen(controller: host)));
      await precachePieces(t);
      await t.pump();
      for (final uci in ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1b5', 'a7a6']) {
        final mover = host.isMyTurn ? host : guest;
        final other = mover == host ? guest : host;
        final n = other.moves.length;
        expect(mover.playUserMove(cg.Move.fromUci(uci)), isTrue);
        await t.runAsync(() async {
          while (other.moves.length == n) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
      }
      await t.pump(const Duration(milliseconds: 300));
      await shot(t, 'game_${e.key}');
      // White moves, then queues two premoves (castling + d3) during
      // Black's turn: shown on the board, played one per turn.
      expect(host.playUserMove(cg.Move.fromUci('b5a4')), isTrue);
      await t.runAsync(() async {
        while (guest.moves.length < 7) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(host.inPremoveMode, isTrue);
      expect(host.queuePremove(cg.Move.fromUci('e1g1')), isTrue);
      expect(host.queuePremove(cg.Move.fromUci('d2d3')), isTrue);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('2 premoves queued'), findsOneWidget);
      await shot(t, 'game_premoves_${e.key}');
      for (final uci in ['g8f6', 'f8e7']) {
        final n = host.moves.length;
        expect(guest.playUserMove(cg.Move.fromUci(uci)), isTrue);
        await t.runAsync(() async {
          while (host.moves.length < n + 2) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
      }
      expect(host.sans.sublist(7), ['Nf6', 'O-O', 'Be7', 'd3']);
      expect(host.premoves, isEmpty);
      await t.pump(const Duration(milliseconds: 300));
      // Draw offer banner on the host's screen.
      guest.offerDraw();
      await t.runAsync(() async {
        while (!host.drawOfferedByOpponent) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('offers a draw'), findsOneWidget);
      await shot(t, 'game_draw_${e.key}');
      // Game over dialog.
      guest.resign();
      await t.runAsync(() async {
        while (!host.isOver) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('You won!'), findsOneWidget);
      expect(find.text('Analyze game'), findsOneWidget);
      await shot(t, 'game_over_${e.key}');

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 3));
      await t.runAsync(() async {
        guest.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      t.view.reset();
    });
  }
}
