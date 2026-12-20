import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small native helpers, done without Flutter plugins:
/// Android goes through a MethodChannel implemented in MainActivity.kt,
/// Windows uses Win32 directly through dart:ffi.
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const _channel = MethodChannel('localchess/native');

  static const soundNames = ['move', 'capture', 'notify', 'lowtime'];

  bool soundsEnabled = true;
  final Map<String, Pointer<Uint8>> _winSounds = {};
  int Function(Pointer<Void>, int, int)? _playSoundW;

  Future<void> init() async {
    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod('multicastLock', true);
        await prepareNetwork();
        for (final name in soundNames) {
          final data = await rootBundle.load('assets/sounds/$name.wav');
          await _channel.invokeMethod('loadSound', {
            'name': name,
            'bytes': data.buffer.asUint8List(),
          });
        }
      } else if (Platform.isWindows) {
        final winmm = DynamicLibrary.open('winmm.dll');
        _playSoundW = winmm.lookupFunction<
            Int32 Function(Pointer<Void>, IntPtr, Uint32),
            int Function(Pointer<Void>, int, int)>('PlaySoundW');
        for (final name in soundNames) {
          final data = await rootBundle.load('assets/sounds/$name.wav');
          final bytes = data.buffer.asUint8List();
          // Kept for the app's lifetime: PlaySound(SND_MEMORY|SND_ASYNC)
          // reads from this buffer while playing.
          final ptr = malloc<Uint8>(bytes.length);
          ptr.asTypedList(bytes.length).setAll(0, bytes);
          _winSounds[name] = ptr;
        }
      }
    } catch (e) {
      debugPrint('Native init failed: $e');
    }
  }

  void play(String name) {
    if (!soundsEnabled) return;
    try {
      if (Platform.isAndroid) {
        _channel.invokeMethod('playSound', name);
      } else if (Platform.isWindows) {
        final ptr = _winSounds[name];
        if (ptr != null && _playSoundW != null) {
          const sndAsync = 0x0001, sndNoDefault = 0x0002, sndMemory = 0x0004;
          _playSoundW!(ptr.cast(), 0, sndAsync | sndNoDefault | sndMemory);
        }
      }
    } catch (_) {}
  }

  /// Android only: makes sure the app's traffic goes over the Wi-Fi when that
  /// Wi-Fi has no internet (e.g. a phone hotspot with mobile data off), instead
  /// of over mobile data. Call before opening sockets; pass [target] when the
  /// address to connect to is known. Returns a number that changes whenever the
  /// routing changed, so callers can reopen sockets created before it.
  Future<int> prepareNetwork([String? target]) async {
    if (!Platform.isAndroid) return 0;
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>(
          'prepareNetwork', target);
      return (r?['generation'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> keepScreenOn(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('keepScreenOn', on);
    } catch (_) {}
  }

  /// Folder for settings.json.
  Future<Directory> dataDir() async {
    if (Platform.isAndroid) {
      try {
        final path = await _channel.invokeMethod<String>('filesDir');
        if (path != null) return Directory(path);
      } catch (_) {}
    }
    final base = Platform.environment['APPDATA'] ??
        Platform.environment['HOME'] ??
        Directory.systemTemp.path;
    final dir = Directory('$base${Platform.pathSeparator}LocalChess');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }
}
