import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

import '../settings.dart';
import 'host_setup_screen.dart';
import 'join_screen.dart';
import 'settings_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _name = TextEditingController(text: AppSettings.instance.playerName);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _saveName() {
    final n = _name.text.trim();
    AppSettings.instance.playerName = n.isEmpty ? 'Player' : n;
    AppSettings.instance.save();
  }

  void _go(Widget screen) {
    _saveName();
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.background,
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => showSettingsSheet(context),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListenableBuilder(
              listenable: AppSettings.instance,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 108,
                      height: 108,
                      decoration: BoxDecoration(
                        color: AppSettings.instance.boardTheme.scheme.darkSquare,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      padding: const EdgeInsets.all(12),
                      child: Image(
                          image: pieceImage(dc.Side.white, dc.Role.knight)),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Local Chess',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textBright,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Play over Wi-Fi or a phone hotspot.\nNo internet needed.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, color: AppColors.textDim),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _name,
                    maxLength: 20,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _saveName(),
                    onTapOutside: (_) => _saveName(),
                    decoration: const InputDecoration(
                      labelText: 'Your name',
                      prefixIcon: Icon(Icons.person_outline),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 20),
                  PrimaryButton(
                    label: 'Host a game',
                    icon: Icons.wifi_tethering,
                    onPressed: () => _go(const HostSetupScreen()),
                  ),
                  const SizedBox(height: 14),
                  SecondaryButton(
                    label: 'Join a game',
                    icon: Icons.login,
                    onPressed: () => _go(const JoinScreen()),
                  ),
                  const SizedBox(height: 28),
                  const _HowTo(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HowTo extends StatelessWidget {
  const _HowTo();
  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: AppColors.textDim, fontSize: 13.5, height: 1.4);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('How it works',
              style: TextStyle(
                  color: AppColors.textBright, fontWeight: FontWeight.w700)),
          SizedBox(height: 6),
          Text(
            '1. Put both devices on the same Wi-Fi, or connect one device to the other\'s mobile hotspot.\n'
            '2. One player taps "Host a game" and picks the settings.\n'
            '3. The other taps "Join a game". The game shows up automatically, or you can type the host\'s IP address.',
            style: style,
          ),
        ],
      ),
    );
  }
}
