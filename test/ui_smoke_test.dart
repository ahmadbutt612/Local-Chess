import 'dart:io';
import 'dart:ui' as ui;

import 'package:chessground/chessground.dart' as cg;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/game_controller.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/net/guest.dart';
import 'package:local_chess/src/net/host.dart';
import 'package:local_chess/src/settings.dart';
import 'package:local_chess/src/ui/board_editor.dart';
import 'package:local_chess/src/ui/game_screen.dart';
import 'package:local_chess/src/ui/home_screen.dart';
import 'package:local_chess/src/ui/host_setup_screen.dart';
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

void main() {
  for (final e in sizes.entries) {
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
            host: '127.0.0.1', port: hl.port, name: 'Bob', clientId: 'b');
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
