import 'dart:io';

import 'package:flutter/material.dart';

import '../platform.dart';
import '../update/updater.dart';
import '../version.dart';
import 'theme.dart';

bool _autoChecked = false;

/// Once per app start: looks for an update quietly (nothing is shown when
/// offline or up to date).
Future<void> autoCheckForUpdates(BuildContext context) async {
  if (_autoChecked) return;
  _autoChecked = true;
  final info = await Updater.instance.check();
  if (info == null || !context.mounted) return;
  await showUpdateDialog(context, info);
}

/// "Check for updates" pressed: always tells the player the outcome.
Future<void> checkForUpdatesNow(BuildContext context) async {
  final u = Updater.instance;
  if (!u.supported) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(
      content: Text('Checking for updates…'), duration: Duration(seconds: 1)));
  final info = await u.check();
  if (!context.mounted) return;
  messenger.hideCurrentSnackBar();
  if (info != null) {
    u.dismissed = false;
    await showUpdateDialog(context, info);
  } else {
    messenger.showSnackBar(SnackBar(
      content: Text(u.stage == UpdateStage.failed
          ? (u.error ?? 'Could not check for updates.')
          : 'Local Chess $kAppVersion is the latest version.'),
    ));
  }
}

Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !info.mandatory,
    builder: (_) => PopScope(
      canPop: !info.mandatory,
      child: _UpdateDialog(info: info),
    ),
  );
}

String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';

class _UpdateDialog extends StatelessWidget {
  const _UpdateDialog({required this.info});
  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final file = info.fileForThisDevice;
        final busy = u.stage == UpdateStage.downloading || u.stage == UpdateStage.installing;
        final List<Widget> body = [
          Text(
            info.mandatory
                ? 'This version ($kAppVersion) can no longer play with the newest one. '
                    'Please update to keep playing.'
                : 'Version ${info.version} is available (you have $kAppVersion).',
            style: const TextStyle(color: AppColors.text),
          ),
          if (info.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text("What's new",
                style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textBright)),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: SingleChildScrollView(
                child: Text(info.notes,
                    style: const TextStyle(color: AppColors.textDim, height: 1.35)),
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (u.stage == UpdateStage.downloading) ...[
            LinearProgressIndicator(value: u.progress > 0 ? u.progress : null),
            const SizedBox(height: 6),
            Text(
              file == null
                  ? 'Downloading…'
                  : 'Downloading… ${(u.progress * 100).round()}% of ${_mb(file.size)}',
              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
          ] else if (u.stage == UpdateStage.installing)
            Text(
              Platform.isAndroid
                  ? 'Follow Android\'s installer to finish the update.'
                  : 'Installing… Local Chess will close and restart.',
              style: const TextStyle(color: AppColors.textDim),
            )
          else if (u.stage == UpdateStage.needsPermission) ...[
            const Text(
              'Android needs your permission to install updates from Local Chess. '
              'Tap "Allow", turn on "Allow from this source", come back, then tap "Install".',
              style: TextStyle(color: AppColors.gold),
            ),
          ] else if (u.stage == UpdateStage.failed && u.error != null)
            Text(u.error!, style: const TextStyle(color: AppColors.red))
          else if (file != null)
            Text('Download size: ${_mb(file.size)}. Your saved games and settings are kept.',
                style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
        ];
        final actions = <Widget>[
          if (!info.mandatory && !busy)
            TextButton(
              onPressed: () {
                u.dismissed = true;
                Navigator.pop(context);
              },
              child: const Text('Later'),
            ),
          if (u.stage == UpdateStage.needsPermission) ...[
            TextButton(
              onPressed: NativeBridge.instance.openInstallSettings,
              child: const Text('Allow'),
            ),
            FilledButton(
              onPressed: () => u.install(),
              child: const Text('Install'),
            ),
          ] else
            FilledButton(
              onPressed: busy ? null : () => u.downloadAndInstall(),
              child: Text(u.stage == UpdateStage.failed ? 'Try again' : 'Update now'),
            ),
        ];
        return AlertDialog(
          title: Text(info.mandatory ? 'Update required' : 'Update available'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: body,
            ),
          ),
          actions: actions,
        );
      },
    );
  }
}
