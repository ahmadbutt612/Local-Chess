import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../game_controller.dart';
import '../models.dart';
import '../net/connection.dart';
import '../net/host.dart';
import '../settings.dart';
import 'game_screen.dart';
import 'theme.dart';

/// Host's waiting room: shows the address to join and waits for a guest.
class LobbyScreen extends StatefulWidget {
  const LobbyScreen({super.key, required this.setup});
  final GameSetup setup;

  @override
  State<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends State<LobbyScreen> {
  HostLink? _link;
  GameController? _controller;
  List<LocalAddress> _addresses = [];
  String? _error;
  bool _handedOver = false;
  Timer? _addrTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final name = AppSettings.instance.playerName;
    final link = HostLink(hostName: name, summary: widget.setup.describe());
    try {
      await link.start();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    if (!mounted) {
      link.dispose();
      return;
    }
    _link = link;
    // The controller starts the game as soon as a guest says hello.
    _controller = GameController.host(
        hostLink: link, setup: widget.setup, myName: name);
    _controller!.addListener(_onController);
    await _refreshAddresses();
    // Addresses can change (e.g. hotspot switched on after opening this).
    _addrTimer =
        Timer.periodic(const Duration(seconds: 3), (_) => _refreshAddresses());
  }

  Future<void> _refreshAddresses() async {
    // Hide mobile-data/VPN addresses: typing one of those can never work.
    var a = await lanAddresses();
    if (a.isEmpty) a = await localAddresses();
    if (mounted) setState(() => _addresses = a);
  }

  void _onController() {
    final c = _controller!;
    if (c.hasGame && !_handedOver && mounted) {
      _handedOver = true;
      c.removeListener(_onController);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => GameScreen(controller: c)),
      );
    }
  }

  @override
  void dispose() {
    _addrTimer?.cancel();
    if (!_handedOver) {
      _controller?.removeListener(_onController);
      if (_controller != null) {
        _controller!.dispose(); // also disposes the link
      } else {
        _link?.dispose();
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final port = _link?.port ?? kGamePort;
    return Scaffold(
      appBar: AppBar(title: const Text('Waiting for opponent')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: _error != null
                ? _errorView()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      const Center(
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: CircularProgressIndicator(strokeWidth: 4),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Your game is open',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textBright),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.setup.describe(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textDim),
                      ),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Your opponent opens Local Chess and taps "Join a game". This game appears there automatically.',
                              style: TextStyle(height: 1.4),
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              'If it doesn\'t appear, they can type this address:',
                              style: TextStyle(color: AppColors.textDim),
                            ),
                            const SizedBox(height: 8),
                            if (_addresses.isEmpty)
                              const Text(
                                'No network found. Connect to Wi-Fi or turn on your hotspot.',
                                style: TextStyle(color: AppColors.gold),
                              ),
                            for (final (i, a) in _addresses.indexed)
                              _AddressRow(
                                address: port == kGamePort
                                    ? a.address
                                    : '${a.address}:$port',
                                interfaceName:
                                    friendlyInterfaceName(a.interfaceName),
                                primary: i == 0,
                              ),
                          ],
                        ),
                      ),
                      if (Platform.isWindows) ...[
                        const SizedBox(height: 14),
                        const Text(
                          'On Windows: if a firewall window pops up, tick both "Private" and "Public" networks and click Allow, otherwise others cannot join.',
                          style:
                              TextStyle(color: AppColors.textDim, fontSize: 13),
                        ),
                      ],
                      const SizedBox(height: 24),
                      SecondaryButton(
                        label: 'Cancel',
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _errorView() => Column(
        children: [
          const Icon(Icons.error_outline, size: 48, color: AppColors.red),
          const SizedBox(height: 12),
          const Text('Could not start hosting',
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textBright)),
          const SizedBox(height: 8),
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          SecondaryButton(
              label: 'Back', onPressed: () => Navigator.pop(context)),
        ],
      );
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({
    required this.address,
    required this.interfaceName,
    required this.primary,
  });
  final String address;
  final String interfaceName;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  address,
                  style: TextStyle(
                    fontSize: primary ? 26 : 18,
                    fontWeight: FontWeight.w700,
                    color: primary ? AppColors.textBright : AppColors.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(interfaceName,
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.textDim)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () => Clipboard.setData(ClipboardData(text: address)),
          ),
        ],
      ),
    );
  }
}

/// Android adapter names (wlan0, swlan0, ap0...) mean little to players.
String friendlyInterfaceName(String name) {
  if (!Platform.isAndroid) return name;
  final n = name.toLowerCase();
  if (n.startsWith('ap') || n.startsWith('swlan') || n.startsWith('softap')) {
    return 'Hotspot';
  }
  if (n.startsWith('wlan')) return 'Wi-Fi / hotspot';
  if (n.startsWith('rndis') || n.startsWith('usb') || n.startsWith('ncm')) {
    return 'USB tethering';
  }
  if (n.startsWith('eth')) return 'Ethernet';
  if (n.startsWith('bt')) return 'Bluetooth tethering';
  return name;
}
