import 'dart:async';

import 'package:flutter/material.dart';

import 'src/library/game_store.dart';
import 'src/net/join_info.dart';
import 'src/platform.dart';
import 'src/settings.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/join_screen.dart';
import 'src/ui/theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load();
  await NativeBridge.instance.init();
  unawaited(GameStore.instance.load());
  runApp(const LocalChessApp());
  // localchess://join links (a host's QR code scanned with the phone camera).
  NativeBridge.instance.links.listen(_openJoinLink);
  final initial = await NativeBridge.instance.initialLink();
  if (initial != null) _openJoinLink(initial);
}

void _openJoinLink(String link) {
  final info = JoinInfo.parse(link);
  if (info == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => JoinScreen(initial: info)),
    );
  });
  WidgetsBinding.instance.scheduleFrame();
}

class LocalChessApp extends StatelessWidget {
  const LocalChessApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local Chess',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomeScreen(),
    );
  }
}
