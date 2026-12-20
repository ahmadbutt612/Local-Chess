import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../game_controller.dart';
import '../net/connection.dart';
import '../net/discovery.dart';
import '../net/guest.dart';
import '../settings.dart';
import 'game_screen.dart';
import 'theme.dart';

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key});
  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final _finder = GameFinder();
  final _ip = TextEditingController(text: AppSettings.instance.lastJoinIp);
  bool _connecting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _finder.start();
  }

  @override
  void dispose() {
    _finder.dispose();
    _ip.dispose();
    super.dispose();
  }

  (String, int)? _parseAddress(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    final parts = t.split(':');
    final host = parts[0].trim();
    final port = parts.length > 1 ? int.tryParse(parts[1].trim()) : kGamePort;
    if (host.isEmpty || port == null) return null;
    return (host, port);
  }

  Future<void> _join(String host, int port) async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _error = null;
    });
    final s = AppSettings.instance;
    final link = GuestLink(
      host: host,
      port: port,
      name: s.playerName,
      clientId: s.clientId,
    );
    try {
      await link.connect();
    } catch (e) {
      link.dispose();
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _error = switch (e) {
          JoinRefused() => e.reason,
          SocketException(:final osError, :final message) =>
            'Could not reach $host. Check that both devices are on the same '
                'Wi-Fi or hotspot and that the host is waiting for an '
                'opponent.\n(${osError?.message.trim() ?? message})',
          TimeoutException() => 'The host did not answer in time.',
          _ => '$e',
        };
      });
      return;
    }
    if (!mounted) {
      link.dispose();
      return;
    }
    final controller =
        GameController.guest(link: link, myName: s.playerName);
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => GameScreen(controller: controller)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Join a game')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  const Expanded(
                      child: SectionTitle('Games on your network')),
                  if (!_connecting)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                ],
              ),
              ListenableBuilder(
                listenable: _finder,
                builder: (context, _) {
                  final games = _finder.games;
                  if (_finder.error != null) {
                    return Text(_finder.error!,
                        style: const TextStyle(color: AppColors.gold));
                  }
                  if (games.isEmpty) {
                    return Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Searching… Ask your opponent to tap "Host a game".\n\n'
                        'Both devices must be on the same Wi-Fi, or one connected to the other\'s hotspot. '
                        'If the game doesn\'t show up, type the address shown on the host\'s screen below.',
                        style: TextStyle(color: AppColors.textDim, height: 1.4),
                      ),
                    );
                  }
                  return Column(
                    children: [
                      for (final g in games)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _GameCard(
                            game: g,
                            enabled: g.open && !_connecting,
                            onTap: () => _join(g.address, g.port),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SectionTitle('Join by IP address'),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ip,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      decoration: const InputDecoration(
                        hintText: 'e.g. 192.168.1.5',
                        prefixIcon: Icon(Icons.lan_outlined),
                      ),
                      onSubmitted: (_) => _joinTyped(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 110,
                    child: PrimaryButton(
                      label: 'Join',
                      big: false,
                      onPressed: _connecting ? null : _joinTyped,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_connecting)
                const Row(
                  children: [
                    SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 12),
                    Text('Connecting…'),
                  ],
                ),
              if (_error != null)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline, color: AppColors.red),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_error!,
                          style: const TextStyle(color: AppColors.red)),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _joinTyped() {
    final addr = _parseAddress(_ip.text);
    if (addr == null) {
      setState(() => _error = 'Enter the IP address shown on the host\'s screen.');
      return;
    }
    AppSettings.instance.lastJoinIp = _ip.text.trim();
    AppSettings.instance.save();
    _join(addr.$1, addr.$2);
  }
}

class _GameCard extends StatelessWidget {
  const _GameCard(
      {required this.game, required this.enabled, required this.onTap});
  final FoundGame game;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Icon(Icons.person, color: AppColors.textDim, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(game.name,
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textBright)),
                    const SizedBox(height: 2),
                    Text(game.summary,
                        style: const TextStyle(color: AppColors.textDim)),
                    Text(game.address,
                        style: const TextStyle(
                            color: AppColors.textDim, fontSize: 12)),
                  ],
                ),
              ),
              if (game.open)
                const Text('JOIN',
                    style: TextStyle(
                        color: AppColors.green, fontWeight: FontWeight.w800))
              else
                const Text('In game',
                    style: TextStyle(color: AppColors.textDim)),
            ],
          ),
        ),
      ),
    );
  }
}
