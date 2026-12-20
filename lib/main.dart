import 'package:flutter/material.dart';

import 'src/platform.dart';
import 'src/settings.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load();
  await NativeBridge.instance.init();
  runApp(const LocalChessApp());
}

class LocalChessApp extends StatelessWidget {
  const LocalChessApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local Chess',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomeScreen(),
    );
  }
}
