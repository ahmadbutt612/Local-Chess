import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/net/discovery.dart';
import 'package:local_chess/src/net/host.dart';

void main() {
  test('a joiner finds a hosted game by UDP broadcast', () async {
    final host = HostLink(hostName: 'Finder Test', summary: '5+3 Blitz');
    await host.start();
    final finder = GameFinder();
    await finder.start();
    final sw = Stopwatch()..start();
    while (finder.games.where((g) => g.name == 'Finder Test').isEmpty &&
        sw.elapsed < const Duration(seconds: 8)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final found = finder.games.where((g) => g.name == 'Finder Test').toList();
    expect(found, isNotEmpty, reason: 'host not discovered');
    expect(found.first.port, host.port);
    expect(found.first.summary, '5+3 Blitz');
    expect(found.first.open, isTrue);
    finder.dispose();
    await host.dispose();
  });
}
