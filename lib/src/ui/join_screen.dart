import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../game_controller.dart';
import '../net/connection.dart';
import '../net/discovery.dart';
import '../net/guest.dart';
import '../net/join_info.dart';
import '../platform.dart';
import '../settings.dart';
import 'game_screen.dart';
import 'theme.dart';
import 'update_dialog.dart';

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, this.initial});

  /// From a scanned QR code / opened link: join right away.
  final JoinInfo? initial;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final _finder = GameFinder();
  final _ip = TextEditingController(text: AppSettings.instance.lastJoinIp);
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  bool _connecting = false;
  String? _error;
  bool _errorNeedsUpdate = false;

  @override
  void initState() {
    super.initState();
    _finder.start();
    final initial = widget.initial;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _joinInfo(initial));
    }
  }

  @override
  void dispose() {
    _finder.dispose();
    _ip.dispose();
    _code.dispose();
    _codeFocus.dispose();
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

  Future<void> _joinInfo(JoinInfo info) async {
    final hosts = await JoinInfo.orderForThisDevice(info.hosts);
    await _join(hosts, info.port, code: info.code);
  }

  Future<void> _scan() async {
    String? text;
    try {
      text = await NativeBridge.instance.scanQr();
    } catch (e) {
      setState(() => _error = 'Could not open the camera ($e).');
      return;
    }
    if (text == null || !mounted) return;
    final info = JoinInfo.parse(text);
    if (info == null) {
      setState(() => _error =
          'That QR code isn\'t a Local Chess game. Scan the code shown on the host\'s "Waiting for opponent" screen.');
      return;
    }
    await _joinInfo(info);
  }

  Future<void> _join(List<String> hosts, int port, {String? code}) async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _error = null;
      _errorNeedsUpdate = false;
    });
    final s = AppSettings.instance;
    final link = GuestLink(
      hosts: hosts,
      port: port,
      name: s.playerName,
      clientId: s.clientId,
      joinCode: code,
    );
    try {
      await link.connect();
    } catch (e) {
      link.dispose();
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _errorNeedsUpdate = e is JoinRefused && e.needsUpdate;
        _error = switch (e) {
          JoinRefused() => e.reason,
          SocketException(:final osError, :final message) =>
            'Could not reach ${hosts.join(' or ')}. Check that both devices are on the same '
                'Wi-Fi or hotspot and that the host is waiting for an '
                'opponent.\n(${osError?.message.trim() ?? message})',
          TimeoutException() => 'The host did not answer in time.',
          _ => '$e',
        };
      });
      if (e is JoinRefused && e.needsCode) {
        _codeFocus.requestFocus();
      }
      return;
    }
    if (!mounted) {
      link.dispose();
      return;
    }
    final controller = GameController.guest(link: link, myName: s.playerName);
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => GameScreen(controller: controller)),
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
    final code = _code.text.trim();
    _join([addr.$1], addr.$2, code: code.isEmpty ? null : code);
  }

  @override
  Widget build(BuildContext context) {
    final canScan = NativeBridge.instance.canScanQr;
    return Scaffold(
      appBar: AppBar(title: const Text('Join a game')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (canScan) ...[
                PrimaryButton(
                  label: 'Scan QR code',
                  icon: Icons.qr_code_scanner,
                  onPressed: _connecting ? null : _scan,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Scan the code on the host\'s screen. Works on any Wi-Fi or hotspot, and for private games.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
              ],
              Row(
                children: [
                  const Expanded(child: SectionTitle('Games on your network')),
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
                      child: Text(
                        'Searching… Ask your opponent to tap "Host a game".\n\n'
                        'Both devices must be on the same Wi-Fi, or one connected to the other\'s hotspot. '
                        '${canScan ? 'If the game doesn\'t show up, scan its QR code' : 'If the game doesn\'t show up, type the address shown on the host\'s screen below'} '
                        '(private games never show up here).',
                        style: const TextStyle(color: AppColors.textDim, height: 1.4),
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
                            enabled: g.open && g.compatible && !_connecting,
                            onTap: () => _join([g.address], g.port),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SectionTitle('Join by IP address'),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _ip,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        hintText: 'e.g. 192.168.1.5',
                        prefixIcon: Icon(Icons.lan_outlined),
                      ),
                      onSubmitted: (_) => _joinTyped(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _code,
                      focusNode: _codeFocus,
                      keyboardType: TextInputType.number,
                      maxLength: 4,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        hintText: 'Code',
                        counterText: '',
                        prefixIcon: Icon(Icons.lock_outline),
                      ),
                      onSubmitted: (_) => _joinTyped(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'The 4-digit code is only needed for private games.',
                style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              PrimaryButton(
                label: 'Join',
                big: false,
                onPressed: _connecting ? null : _joinTyped,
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_error!,
                              style: const TextStyle(color: AppColors.red)),
                          if (_errorNeedsUpdate)
                            TextButton.icon(
                              onPressed: () => checkForUpdatesNow(context),
                              icon: const Icon(Icons.system_update),
                              label: const Text('Check for updates'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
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
    final Widget status;
    if (!game.compatible) {
      status = const Text('Update\nneeded',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.gold, fontSize: 12.5));
    } else if (game.open) {
      status = const Text('JOIN',
          style: TextStyle(color: AppColors.green, fontWeight: FontWeight.w800));
    } else {
      status = const Text('In game', style: TextStyle(color: AppColors.textDim));
    }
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
                    Text(
                        game.appVersion == null
                            ? game.address
                            : '${game.address}  •  v${game.appVersion}',
                        style: const TextStyle(
                            color: AppColors.textDim, fontSize: 12)),
                  ],
                ),
              ),
              status,
            ],
          ),
        ),
      ),
    );
  }
}
