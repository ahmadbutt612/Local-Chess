# Local Chess

Chess over your local network (Wi-Fi or a phone hotspot). No internet and no accounts are needed. Android phones and Windows PCs can play each other. Games are saved on your device and can be analysed with Stockfish 19, also offline.

## Downloads

Get the latest version from **[Releases](https://github.com/ahmadbutt612/Local-Chess/releases/latest)**:

| File | For |
|---|---|
| `LocalChess.apk` | Android phones and tablets (Android 7.0+; analysis needs 64-bit Android) |
| `LocalChess-Setup.exe` | Windows 10/11 (64-bit) installer |
| `LocalChess-Windows-Portable.zip` | Windows without installing: unzip and run `LocalChess.exe` |

**Android:** open the APK on the phone. Allow "Install unknown apps" for your file manager or browser when asked.

**Windows:** run `LocalChess-Setup.exe`. Windows SmartScreen may say "Windows protected your PC" because the app isn't code-signed. Click **More info → Run anyway**. The installer also adds a Windows Firewall rule so other devices can connect to games you host.

**Updates:** when the app starts with internet, it checks GitHub for a newer version and offers to install it (Android asks you to confirm the install; Windows asks for administrator permission). Without internet it simply starts as usual. Version 1.0.0 had no updater, so install 1.1.0 by hand once.

## Playing

1. Put both devices on the same Wi-Fi, **or** turn on a phone's hotspot and connect the other device to it. The hotspot phone can be the host or the guest, and it does not need mobile data.
2. One player taps **Host a game** and chooses:
   - **Variant**: Standard, Freestyle (Chess960), or Custom position (board editor / FEN)
   - **Time control**: presets from 1+0 to 30+20, unlimited, or custom. Turn on **Time odds** to give each player a different clock.
   - **Material odds**: pawn, knight, bishop, rook, queen, two knights, rook and knight, or queen and rook, given by you or your opponent.
   - **Your colour**: white, black or random
   - **Who can join**: *Anyone nearby* (the game shows up in everyone's list) or *QR code only* (hidden; joining needs the QR code or a 4-digit join code)
3. The host's screen shows a **QR code**. The other player taps **Join a game**, then:
   - **Scan QR code** (Android), which works on any network, even when the game doesn't show up in the list, or
   - taps the game in the list, or
   - types the IP address (and the join code, for private games).

During a game you can drag or tap to move, **premove** (several moves in a row, like chess.com), offer a draw, resign, abort (before both sides have moved), flip the board, draw arrows (right-click drag on PC, or hold an empty square with one finger and draw with another on a phone) and step back through the moves. On a PC, the arrow keys step through moves, **F** flips the board and **Esc** or a right-click cancels premoves. After the game you can offer a rematch; colours swap each game.

While you step back through the moves (during or after the game), the clocks show the time each player had at that move; on a PC the move list also shows the clock after every move.

Clocks start once both sides have made their first move, as on lichess. Threefold repetition, the 50-move rule, stalemate and insufficient material end the game as a draw automatically. If the connection drops, the guest reconnects on its own and the game continues where it left off. If the guest stays away for more than 30 seconds, the host can claim the win.

### Pass and play and the chess clock

- **Pass and play**: two players on one device, no network. Same options as hosting (variant, time control, time and material odds), with a name for each player. The board flips after each move so the player to move is at the bottom (turn this off in the setup or the game menu). Draw, resign (the player to move resigns), **take back** and rematch (colours swap) work instantly. Games are saved in My games with both names.
- **Chess clock**: for games on a real board. The top half faces the player opposite. Black taps first to start White's clock, then each player taps their side after moving. Presets or custom times with **increment**, **delay** or **Bronstein**, time odds, extra time after move N (e.g. +30 min after move 40), pause, reset and move counters. Long-press a clock to add or remove time. On a PC, **Space** switches the clock and **P** pauses.

### My games, analysis and PGN

- Every game is saved automatically in **My games** (aborted games are not). Delete games one by one, select several, or delete all.
- **Analyze** any game (or use the **Analysis board** on the home screen): Stockfish 19 runs on the device and shows the evaluation bar, up to 5 engine lines, best-move arrows and the opponent's threats. Search depth, threads and memory are adjustable. Make your own moves on the board to explore variations (the board's colours fade while you're off the game's own moves); long-press (or right-click) a move to delete it or make it the main line.
- **Export PGN**: copy, save as a `.pgn` file, or share (Android). Variations, comments and clock times are included.
- **Import PGN**: paste or open a file in My games or the analysis board. The PGN is checked strictly (headers, move text, start position and every move must be legal) and you are told exactly what's wrong if it isn't valid. Standard chess and Chess960 are supported.

Board themes (chess.com-style green, lichess brown and more), piece sets, sounds, legal-move dots, coordinates, premoves (off / one move / multiple), auto-queen and **Check for updates** are in **Settings** (gear icon).

## If the game doesn't show up in "Join a game"

- Scan the host's QR code instead (or type the IP address and join code shown on the host's screen). Private games never appear in the list.
- Check both devices are on the same network. A phone on mobile data is not on the hotspot's network; it must be *connected to* the hotspot.
- Some routers (guest networks, "AP/client isolation") block devices from talking to each other. A phone hotspot avoids this.
- The hotspot does **not** need mobile data. Android normally sends all traffic over mobile data when the Wi-Fi it is on has no internet. Local Chess detects this and keeps game traffic on the Wi-Fi. If Android asks "This network has no internet access. Stay connected?", choose **Yes / Stay connected**.
- Portable Windows version: when Windows asks about the firewall the first time you host, tick both **Private** and **Public** and click **Allow**.
- "Update needed": the two devices run app versions that can't play each other. Update both (Settings → Check for updates).

Ports used: TCP 47474 (game) and UDP 47475/47476 (finding games).

## Building and releasing

Requires Flutter 3.38+, the Android SDK, Visual Studio 2022 Build Tools (C++ workload), Inno Setup 6, and [GitHub CLI](https://cli.github.com) (`gh auth login` once) for publishing.

```
powershell -ExecutionPolicy Bypass -File tool\fetch_stockfish.ps1   # Stockfish 19 binaries (~100 MB each, not in git)
flutter test                                                         # rules, network, PGN, premove, engine tests
powershell -ExecutionPolicy Bypass -File tool\release.ps1 -NoPublish # builds everything into dist\
```

To publish a new version:

1. Raise `version:` in `pubspec.yaml` **and** `kAppVersion` / `kAppBuild` in `lib/src/version.dart` (a test checks they match). The build number must go up for Android to accept the update.
2. Commit and push.
3. `powershell -ExecutionPolicy Bypass -File tool\release.ps1 -NotesFile notes.md` builds the APK, the Windows installer and portable zip, writes `version.json` (sizes and SHA-256 hashes), and creates the GitHub release. Installed apps pick it up the next time they start online.

**Keeping versions compatible:** different app versions must stay able to play each other. In the network protocol (`lib/src/net/`), only *add* optional fields and message types; never rename or remove them. If a change truly breaks older apps, bump `kProtocolVersion` in `lib/src/net/connection.dart` and release with `-MinVersion <new version>`: older apps are then told to update before they can play.

The APK is signed with `android/app/localchess-release.jks` (passwords in `android/key.properties`). Both are kept out of git. **Keep them safe:** Android only installs an update over an existing install if it is signed with the same key.

### Code map

- `lib/src/models.dart`: time controls, game setup, odds, Chess960, results
- `lib/src/game_controller.dart`: game state, clocks, rules, premove queue, sync between devices, saving games
- `lib/src/premove.dart`: premove targets and the queued-move board
- `lib/src/net/`: TCP connection with heartbeat, host (private games, join codes, version check), guest with auto-reconnect, UDP discovery, QR join links
- `lib/src/engine/stockfish.dart`: runs Stockfish over UCI
- `lib/src/analysis/`: move tree with variations, analysis state
- `lib/src/pgn.dart`: PGN export and strict import
- `lib/src/library/`: saved games
- `lib/src/update/updater.dart`: GitHub release check, download, install
- `lib/src/ui/`: screens (home, host setup, lobby with QR code, join, game, analysis, my games, board editor, settings)
- `android/.../MainActivity.kt`: sounds, screen-on, Wi-Fi routing, QR scanner, update install, PGN files, join links
- `windows/runner/native_channel.cpp`: file dialogs and launching the updater on Windows

Built with [Flutter](https://flutter.dev), lichess' [chessground](https://pub.dev/packages/chessground) board and [dartchess](https://pub.dev/packages/dartchess) rules (GPL-3.0), [zxing-android-embedded](https://github.com/journeyapps/zxing-android-embedded) for QR scanning, and [Stockfish 19](https://stockfishchess.org) (GPL-3.0, unmodified official builds; source: https://github.com/official-stockfish/Stockfish/tree/sf_19).
