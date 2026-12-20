import 'dart:async';

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:local_chess/src/game_controller.dart';
import 'package:local_chess/src/models.dart';
import 'package:local_chess/src/net/guest.dart';
import 'package:local_chess/src/net/host.dart';

Future<void> until(bool Function() cond,
    {Duration timeout = const Duration(seconds: 8)}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > timeout) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class Pair {
  Pair(this.host, this.guest, this.guestLink);
  final GameController host;
  final GameController guest;
  final GuestLink guestLink;

  GameController get white =>
      host.myColor == dc.Side.white ? host : guest;
  GameController get black =>
      host.myColor == dc.Side.black ? host : guest;

  Future<void> dispose() async {
    host.dispose();
    guest.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<Pair> connect(GameSetup setup) async {
  final hostLink = HostLink(hostName: 'Hosty', summary: setup.describe());
  await hostLink.start();
  final host =
      GameController.host(hostLink: hostLink, setup: setup, myName: 'Hosty');
  final guestLink = GuestLink(
      hosts: const ['127.0.0.1'],
      port: hostLink.port,
      name: 'Guesty',
      clientId: 'guest-1');
  await guestLink.connect();
  final guest = GameController.guest(link: guestLink, myName: 'Guesty');
  await until(() => host.hasGame && guest.hasGame);
  return Pair(host, guest, guestLink);
}

bool play(GameController c, String uci) =>
    c.playUserMove(cg.Move.fromUci(uci));

