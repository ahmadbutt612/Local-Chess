import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

import '../settings.dart';
import 'analysis_screen.dart';
import 'chess_clock_screen.dart';
import 'host_setup_screen.dart';
import 'join_screen.dart';
import 'library_screen.dart';
import 'settings_sheet.dart';
import 'theme.dart';
import 'update_dialog.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _name = TextEditingController(text: AppSettings.instance.playerName);

  @override
  void initState() {
    super.initState();
    // Look for a newer version on GitHub (quietly; offline is fine).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) autoCheckForUpdates(context);
    });
  }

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
                    'Play over Wi-Fi, a phone hotspot or on one device.\nNo internet needed.',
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
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _SmallButton(
                          icon: Icons.people_alt_outlined,
                          label: 'Pass and play',
                          onTap: () =>
                              _go(const HostSetupScreen(local: true)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SmallButton(
                          icon: Icons.timer_outlined,
                          label: 'Chess clock',
                          onTap: () => _go(const ChessClockScreen()),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _SmallButton(
                          icon: Icons.history,
                          label: 'My games',
                          onTap: () => _go(const LibraryScreen()),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SmallButton(
                          icon: Icons.insights,
                          label: 'Analysis board',
                          onTap: () => _go(AnalysisScreen.board()),
                        ),
                      ),
                    ],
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

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, color: AppColors.textBright, size: 26),
              const SizedBox(height: 6),
              Text(label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppColors.textBright, fontWeight: FontWeight.w700)),
            ],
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
            '3. The other taps "Join a game" and taps the game in the list, scans the host\'s QR code, or types the host\'s IP address.',
            style: style,
          ),
        ],
      ),
    );
  }
}
