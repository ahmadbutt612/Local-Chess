import 'dart:io';

import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/library/game_record.dart';
import 'package:local_chess/src/library/game_store.dart';
import 'package:local_chess/src/models.dart';

import 'helpers.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('lc_games_');
    GameStore.instance.useDirectory(dir);
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('both players get the finished game saved, with clocks', () async {
    final p = await connect(GameSetup(
        colorChoice: ColorChoice.white,
        hostTime: const TimeControl(60000, 2000),
        guestTime: const TimeControl(60000, 2000)));
    for (final (white, uci) in [
      (true, 'f2f3'),
      (false, 'e7e5'),
      (true, 'g2g4'),
      (false, 'd8h4'),
    ]) {
      final mover = white ? p.white : p.black;
      final other = white ? p.black : p.white;
      final n = other.moves.length;
      expect(play(mover, uci), isTrue);
      await until(() => other.moves.length == n + 1);
    }
    await until(() => p.host.isOver && p.guest.isOver);
    await until(() => GameStore.instance.games.length == 2);
    await p.dispose();

    // Read back from disk, as after an app restart.
    GameStore.instance.useDirectory(dir);
    await GameStore.instance.load();
    final games = GameStore.instance.games;
    expect(games, hasLength(2));
    final hostGame = games.firstWhere((g) => g.myColor == dc.Side.white);
    expect(hostGame.white, 'Hosty');
    expect(hostGame.black, 'Guesty');
    expect(hostGame.moves, ['f2f3', 'e7e5', 'g2g4', 'd8h4']);
    expect(hostGame.result, '0-1');
    expect(hostGame.endReason, EndReason.checkmate);
    expect(hostGame.outcomeForMe, 'loss');
    expect(hostGame.clocks, hasLength(4));
    expect(hostGame.clocks.every((c) => c != null && c > 50000 && c <= 62000), isTrue,
        reason: '${hostGame.clocks}');
    final guestGame = games.firstWhere((g) => g.myColor == dc.Side.black);
    expect(guestGame.outcomeForMe, 'win');

    await GameStore.instance.delete([hostGame.id]);
    expect(GameStore.instance.games, hasLength(1));
    expect(File('${dir.path}/${hostGame.id}.json').existsSync(), isFalse);
  });

  test('aborted games are not kept', () async {
    final p = await connect(GameSetup(colorChoice: ColorChoice.white));
    expect(play(p.white, 'e2e4'), isTrue);
    await until(() => p.black.moves.length == 1);
    p.black.abort();
    await until(() => p.host.isOver && p.guest.isOver);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(GameStore.instance.games, isEmpty);
    await p.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json')), isEmpty);
  });

  test('records survive a JSON round trip', () {
    final r = GameRecord(
      id: 'x',
      date: DateTime(2026, 12, 20, 10, 30),
      white: 'A',
      black: 'B',
      startFen: kStandardFen,
      moves: ['e2e4'],
      clocks: [null],
      myColor: dc.Side.black,
      whiteTime: const TimeControl(180000, 2000),
      blackTime: const TimeControl(180000, 2000),
      result: '1/2-1/2',
      endReason: EndReason.agreement,
    );
    final back = GameRecord.fromJson(r.toJson());
    expect(back.toJson(), r.toJson());
    expect(back.outcomeForMe, 'draw');
    expect(back.timeLabel, '3+2 Blitz');
  });
}
