import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../platform.dart';
import '../version.dart';

/// One downloadable file of a release, as listed in version.json.
class UpdateFile {
  UpdateFile({required this.name, required this.size, required this.sha256});
  final String name;
  final int size;
  final String sha256;

  static UpdateFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'], size = j['size'], sha = j['sha256'];
    if (name is! String || size is! num || sha is! String) return null;
    return UpdateFile(name: name, size: size.toInt(), sha256: sha.toLowerCase());
  }
}

/// The contents of `version.json`, attached to every GitHub release:
///
/// ```json
/// { "version": "1.1.0", "build": 2, "minVersion": "1.0.0",
///   "date": "2026-12-20", "notes": "What's new...",
///   "files": { "android": {"name": "LocalChess.apk", "size": 1, "sha256": "..."},
///              "windows": {...setup exe...}, "windowsPortable": {...zip...} } }
/// ```
///
/// Apps older than `minVersion` must update before they can play (raise it
/// when the network protocol changes in a way older apps can't handle).
class UpdateInfo {
  UpdateInfo({
    required this.version,
    required this.build,
    required this.minVersion,
    required this.notes,
    required this.files,
    this.date,
  });

  final String version;
  final int build;
  final String minVersion;
  final String notes;
  final String? date;
  final Map<String, UpdateFile> files;

  bool get isNewer =>
      compareVersions(version, kAppVersion) > 0 ||
      (compareVersions(version, kAppVersion) == 0 && build > kAppBuild);

  /// This app is too old to keep playing: the update can't be skipped.
  bool get mandatory => compareVersions(kAppVersion, minVersion) < 0;

  static String get platformKey {
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) {
      return NativeBridge.instance.windowsInstalled
          ? 'windows'
          : 'windowsPortable';
    }
    return 'other';
  }

  UpdateFile? get fileForThisDevice => files[platformKey];

  Uri downloadUri(UpdateFile f) => Uri.parse(
      'https://github.com/$kGitHubRepo/releases/download/v$version/${Uri.encodeComponent(f.name)}');

  static UpdateInfo parse(Map<String, dynamic> j) {
    final version = j['version'];
    if (version is! String || version.isEmpty) {
      throw const FormatException('version.json has no version');
    }
    final files = <String, UpdateFile>{};
    final rawFiles = j['files'];
    if (rawFiles is Map) {
      rawFiles.forEach((k, v) {
        final f = UpdateFile.fromJson(v);
        if (k is String && f != null) files[k] = f;
      });
    }
    return UpdateInfo(
      version: version,
      build: (j['build'] as num?)?.toInt() ?? 0,
      minVersion: j['minVersion'] as String? ?? '0.0.0',
      notes: (j['notes'] as String? ?? '').trim(),
      date: j['date'] as String?,
      files: files,
    );
  }
}

enum UpdateStage {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  needsPermission,
  installing,
  failed,
}

/// Checks GitHub for a newer release and installs it.
///
/// Offline (e.g. playing over a hotspot without internet) the check simply
/// fails quietly and the app works as usual.
class Updater extends ChangeNotifier {
  Updater._();
  static final Updater instance = Updater._();

  static final Uri versionUri = Uri.parse(
      'https://github.com/$kGitHubRepo/releases/latest/download/version.json');

  UpdateStage stage = UpdateStage.idle;
  UpdateInfo? info;
  double progress = 0;
  String? error;
  String? _downloaded;

  /// The user tapped "Later" for this version during this run of the app.
  bool dismissed = false;

  bool get supported => Platform.isAndroid || Platform.isWindows;
  bool get busy =>
      stage == UpdateStage.checking ||
      stage == UpdateStage.downloading ||
      stage == UpdateStage.installing;

  void _set(UpdateStage s, {String? err}) {
    stage = s;
    error = err;
    notifyListeners();
  }

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'LocalChess/$kAppVersion';

  /// Returns the newer release, or null when up to date, offline, or the
  /// check failed. Never throws.
  Future<UpdateInfo?> check() async {
    if (!supported || busy) return null;
    _set(UpdateStage.checking);
    final client = _client();
    try {
      final req = await client.getUrl(versionUri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        await res.drain<void>();
        // 404: no release with a version.json yet.
        _set(UpdateStage.upToDate);
        return null;
      }
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 12));
      final parsed = UpdateInfo.parse(jsonDecode(body) as Map<String, dynamic>);
      if (!parsed.isNewer || parsed.fileForThisDevice == null) {
        _set(UpdateStage.upToDate);
        return null;
      }
      info = parsed;
      _set(UpdateStage.available);
      return parsed;
    } catch (e) {
      debugPrint('Update check failed: $e');
      _set(UpdateStage.failed, err: 'Could not check for updates. Are you online?');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads (if needed) and starts installing [info]'s file for this
  /// device. On Windows the app exits so the installer can replace it.
  Future<void> downloadAndInstall() async {
    final i = info;
    final file = i?.fileForThisDevice;
    if (i == null || file == null || busy) return;
    try {
      _downloaded ??= await _download(i, file);
      await install();
    } catch (e) {
      debugPrint('Update failed: $e');
      _set(UpdateStage.failed,
          err: e is UpdateException ? e.message : 'The update failed: $e');
    }
  }

  Future<String> _download(UpdateInfo i, UpdateFile f) async {
    _set(UpdateStage.downloading);
    progress = 0;
    final dir = Directory(
        '${(await NativeBridge.instance.cacheDir()).path}${Platform.pathSeparator}updates');
    if (dir.existsSync()) {
      // Old downloads.
      for (final e in dir.listSync()) {
        try {
          e.deleteSync(recursive: true);
        } catch (_) {}
      }
    } else {
      dir.createSync(recursive: true);
    }
    final target = File('${dir.path}${Platform.pathSeparator}${f.name}');
    final part = File('${target.path}.part');
    final client = _client();
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    IOSink? out;
    try {
      final req = await client.getUrl(i.downloadUri(f));
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw UpdateException(
            'Download failed (HTTP ${res.statusCode}). Try again later.');
      }
      final total = res.contentLength > 0 ? res.contentLength : f.size;
      out = part.openWrite();
      var received = 0;
      var lastNotify = DateTime.now();
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        out.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (DateTime.now().difference(lastNotify).inMilliseconds > 120) {
          lastNotify = DateTime.now();
          progress = total > 0 ? received / total : 0;
          notifyListeners();
        }
      }
      await out.flush();
      await out.close();
      out = null;
      hasher.close();
      if (received != f.size || digestSink.value.toString() != f.sha256) {
        try {
          part.deleteSync();
        } catch (_) {}
        throw UpdateException(
            'The download was damaged (checksum mismatch). Please try again.');
      }
      if (target.existsSync()) target.deleteSync();
      part.renameSync(target.path);
      progress = 1;
      notifyListeners();
      return target.path;
    } on TimeoutException {
      throw UpdateException('The download stalled. Check your internet and try again.');
    } on SocketException {
      throw UpdateException('Lost the internet connection while downloading.');
    } finally {
      await out?.close();
      client.close(force: true);
    }
  }

  /// Hands the downloaded file to the system installer.
  Future<void> install() async {
    final path = _downloaded;
    if (path == null) return;
    if (Platform.isAndroid) {
      if (!await NativeBridge.instance.canInstallApks()) {
        _set(UpdateStage.needsPermission);
        return;
      }
      _set(UpdateStage.installing);
      await NativeBridge.instance.installApk(path);
      // Android's installer takes over; if the user backs out we can retry.
      Timer(const Duration(seconds: 2), () {
        if (stage == UpdateStage.installing) _set(UpdateStage.available);
      });
      return;
    }
    if (Platform.isWindows) {
      _set(UpdateStage.installing);
      if (path.toLowerCase().endsWith('.exe')) {
        // Silent setup closes nothing we need: we exit right after it starts.
        // It relaunches Local Chess when done (see installer/LocalChess.iss).
        final ok = await NativeBridge.instance.shellOpen(
            path, '/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS');
        if (!ok) {
          _set(UpdateStage.available);
          throw UpdateException(
              'The update was cancelled. Windows needs your permission to install it.');
        }
      } else {
        await _startPortableUpdate(path);
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      exit(0);
    }
  }

  /// Portable (zip) copy: unpack next to the download, then a small
  /// PowerShell script waits for this app to exit, copies the new files over
  /// it and starts it again.
  Future<void> _startPortableUpdate(String zipPath) async {
    final dir = File(zipPath).parent.path;
    final unpack = Directory('$dir\\unpacked');
    if (unpack.existsSync()) unpack.deleteSync(recursive: true);
    unpack.createSync(recursive: true);
    final tar = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\tar.exe';
    final r = await Process.run(tar, ['-xf', zipPath, '-C', unpack.path]);
    if (r.exitCode != 0) {
      throw UpdateException('Could not unpack the update: ${r.stderr}');
    }
    // The zip holds one "Local Chess" folder.
    var src = unpack.path;
    final inner = unpack.listSync().whereType<Directory>().toList();
    if (inner.length == 1 &&
        !File('${unpack.path}\\LocalChess.exe').existsSync()) {
      src = inner.first.path;
    }
    if (!File('$src\\LocalChess.exe').existsSync()) {
      throw UpdateException('The update package looks wrong (no LocalChess.exe).');
    }
    final script = File('$dir\\apply-update.ps1');
    script.writeAsStringSync(r'''
param([int]$ProcId, [string]$Src, [string]$Dst, [string]$Exe)
try { Wait-Process -Id $ProcId -Timeout 30 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 500
$ok = $false
for ($i = 0; $i -lt 15 -and -not $ok; $i++) {
  try {
    Copy-Item -Path (Join-Path $Src '*') -Destination $Dst -Recurse -Force -ErrorAction Stop
    $ok = $true
  } catch { Start-Sleep -Seconds 1 }
}
Start-Process -FilePath $Exe
''');
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        script.path,
        '-ProcId',
        '$pid',
        '-Src',
        src,
        '-Dst',
        NativeBridge.instance.exeDir,
        '-Exe',
        Platform.resolvedExecutable,
      ],
      mode: ProcessStartMode.detached,
    );
  }
}

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
