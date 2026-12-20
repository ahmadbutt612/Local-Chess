import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../platform.dart';
import 'game_record.dart';

/// Saved games: one JSON file per game in `<app data>/games/`.
class GameStore extends ChangeNotifier {
  GameStore._();
  static final GameStore instance = GameStore._();

  Directory? _dir;
  final Map<String, GameRecord> _games = {};
  bool _loaded = false;
  Future<void>? _loading;

  bool get loaded => _loaded;

  /// Newest first.
  List<GameRecord> get games => _games.values.toList()
    ..sort((a, b) => b.date.compareTo(a.date));

  GameRecord? byId(String id) => _games[id];

  /// Uses [dir] instead of the app's data folder (tests).
  @visibleForTesting
  void useDirectory(Directory dir) {
    _dir = dir;
    _games.clear();
    _loaded = false;
    _loading = null;
  }

  Future<Directory> _folder() async {
    if (_dir != null) return _dir!;
    final base = await NativeBridge.instance.dataDir();
    final d = Directory('${base.path}${Platform.pathSeparator}games');
    if (!d.existsSync()) d.createSync(recursive: true);
    return _dir = d;
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final dir = await _folder();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      await for (final e in dir.list()) {
        if (e is! File || !e.path.endsWith('.json')) continue;
        try {
          final r = GameRecord.fromJson(
              jsonDecode(await e.readAsString()) as Map<String, dynamic>);
          _games[r.id] = r;
        } catch (err) {
          debugPrint('Skipping unreadable game ${e.path}: $err');
        }
      }
    } catch (e) {
      debugPrint('Could not load games: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  static String newId() {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final rnd = Random().nextInt(1 << 24).toRadixString(36).padLeft(5, '0');
    return '$stamp-$rnd';
  }

  /// Writes the game (atomically: temp file, then rename).
  Future<void> save(GameRecord r) async {
    _games[r.id] = r;
    notifyListeners();
    try {
      final dir = await _folder();
      final file = File('${dir.path}${Platform.pathSeparator}${r.id}.json');
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(r.toJson()), flush: true);
      await tmp.rename(file.path);
    } catch (e) {
      debugPrint('Could not save game ${r.id}: $e');
    }
  }

  Future<void> delete(Iterable<String> ids) async {
    final list = ids.toList();
    for (final id in list) {
      _games.remove(id);
    }
    notifyListeners();
    final dir = await _folder();
    for (final id in list) {
      try {
        final f = File('${dir.path}${Platform.pathSeparator}$id.json');
        if (f.existsSync()) await f.delete();
      } catch (e) {
        debugPrint('Could not delete game $id: $e');
      }
    }
  }
}
