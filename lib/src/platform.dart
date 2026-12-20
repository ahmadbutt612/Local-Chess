import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small native helpers, done without Flutter plugins:
/// Android goes through a MethodChannel implemented in MainActivity.kt,
/// Windows through the same channel name in windows/runner/native_channel.cpp
/// plus Win32 calls via dart:ffi.
class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const _channel = MethodChannel('localchess/native');

  static const soundNames = ['move', 'capture', 'notify', 'lowtime'];

  bool soundsEnabled = true;
  final Map<String, Pointer<Uint8>> _winSounds = {};
  int Function(Pointer<Void>, int, int)? _playSoundW;

  /// localchess://join links opened while the app runs (Android).
  final _links = StreamController<String>.broadcast();
  Stream<String> get links => _links.stream;

  Future<void> init() async {
    try {
      if (Platform.isAndroid) {
        _channel.setMethodCallHandler((call) async {
          if (call.method == 'onLink' && call.arguments is String) {
            _links.add(call.arguments as String);
          }
          return null;
        });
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

  /// Under `flutter test`: a throwaway folder, so tests never touch the
  /// player's real settings or saved games.
  static final Directory? _testDir = Platform.environment.containsKey('FLUTTER_TEST')
      ? Directory.systemTemp.createTempSync('localchess_test_')
      : null;

  /// Folder for settings.json and saved games.
  Future<Directory> dataDir() async {
    if (_testDir != null) return _testDir!;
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

  /// Folder for temporary files (downloaded updates).
  Future<Directory> cacheDir() async {
    if (_testDir != null) return _testDir!;
    if (Platform.isAndroid) {
      try {
        final path = await _channel.invokeMethod<String>('cacheDir');
        if (path != null) return Directory(path);
      } catch (_) {}
    }
    final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    final dir = Directory('$base${Platform.pathSeparator}LocalChess'
        '${Platform.pathSeparator}cache');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// Folder of the running Windows exe.
  String get exeDir => File(Platform.resolvedExecutable).parent.path;

  /// True when this Windows copy was installed with the setup program (so an
  /// update should run the new setup, rather than replace files in place).
  bool get windowsInstalled =>
      Platform.isWindows &&
      File('$exeDir${Platform.pathSeparator}unins000.exe').existsSync();

  /// Path of the bundled Stockfish program, or null if it isn't there.
  Future<String?> stockfishPath() async {
    final candidates = <String>[];
    final override = Platform.environment['LOCALCHESS_STOCKFISH'];
    if (override != null && override.isNotEmpty) candidates.add(override);
    if (Platform.isAndroid) {
      try {
        final dir = await _channel.invokeMethod<String>('nativeLibDir');
        if (dir != null) candidates.add('$dir/libstockfish.so');
      } catch (_) {}
    } else if (Platform.isWindows) {
      candidates.add('$exeDir\\stockfish\\stockfish.exe');
      // `flutter run` / tests from the project folder.
      candidates.add('${Directory.current.path}\\windows\\engine\\stockfish.exe');
    }
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  // ------------------------------------------------------------- updates

  Future<bool> canInstallApks() async {
    try {
      return await _channel.invokeMethod<bool>('canInstallApks') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openInstallSettings() async {
    try {
      await _channel.invokeMethod('openInstallSettings');
    } catch (_) {}
  }

  /// Opens Android's installer for a downloaded APK.
  Future<void> installApk(String path) =>
      _channel.invokeMethod('installApk', path);

  /// Windows: starts a program (or opens a URL/file) the way Explorer would,
  /// including the UAC prompt for programs that need administrator rights.
  Future<bool> shellOpen(String file, [String args = '']) async {
    try {
      return await _channel.invokeMethod<bool>(
              'shellOpen', {'file': file, 'args': args}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------ QR, links

  bool get canScanQr => Platform.isAndroid;

  /// Opens the camera scanner (Android). Returns the scanned text, or null
  /// if cancelled.
  Future<String?> scanQr() => _channel.invokeMethod<String>('scanQr');

  /// The localchess:// link the app was launched with, if any (Android).
  Future<String?> initialLink() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('initialLink');
    } catch (_) {
      return null;
    }
  }

  // --------------------------------------------------------- files, share

  bool get canShare => Platform.isAndroid;

  /// Android share sheet. With [fileName], also attaches the text as a file.
  Future<void> share(String text, {String? subject, String? fileName}) =>
      _channel.invokeMethod('share',
          {'text': text, 'subject': subject, 'fileName': fileName});

  /// Lets the user choose where to save [text]. Returns false if cancelled.
  Future<bool> saveTextFile(String fileName, String text,
      {String filterName = 'PGN files', String ext = 'pgn'}) async {
    if (Platform.isAndroid) {
      return await _channel.invokeMethod<bool>('saveDocument', {
            'fileName': fileName,
            'text': text,
            'mime': ext == 'pgn' ? 'application/x-chess-pgn' : 'text/plain',
          }) ??
          false;
    }
    final path = await _channel.invokeMethod<String>('saveFile', {
      'fileName': fileName,
      'text': text,
      'filterName': filterName,
      'ext': ext,
    });
    return path != null;
  }

  /// Lets the user pick a text file and returns its contents, or null.
  Future<String?> openTextFile(
      {String filterName = 'PGN files', String ext = 'pgn'}) {
    if (Platform.isAndroid) {
      return _channel.invokeMethod<String>('openDocument');
    }
    return _channel.invokeMethod<String>(
        'openFile', {'filterName': filterName, 'ext': ext});
  }
}
