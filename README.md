# Local Chess

Chess over your local network (Wi-Fi or a phone hotspot). No internet and no accounts are needed. Android phones and Windows PCs can play each other.

## Downloads (in `dist/`)

| File | For |
|---|---|
| `LocalChess.apk` | Android phones and tablets (Android 7.0+) |
| `LocalChess-Setup.exe` | Windows 10/11 (64-bit) installer |
| `LocalChess-Windows-Portable.zip` | Windows without installing: unzip and run `LocalChess.exe` |

**Android:** copy the APK to the phone and open it. Allow "Install unknown apps" for your file manager or browser when asked.

**Windows:** run `LocalChess-Setup.exe`. Windows SmartScreen may say "Windows protected your PC" because the app isn't code-signed. Click **More info → Run anyway**. The installer also adds a Windows Firewall rule so other devices can connect to games you host.

## Playing

1. Put both devices on the same Wi-Fi, **or** turn on a phone's hotspot and connect the other device to it. The hotspot phone can be the host or the guest.
2. One player taps **Host a game** and chooses:
   - **Variant**: Standard, Freestyle (Chess960), or Custom position (board editor / FEN)
   - **Time control**: presets from 1+0 to 30+20, unlimited, or custom. Turn on **Time odds** to give each player a different clock.
   - **Material odds**: pawn, knight, bishop, rook, queen, two knights, rook and knight, or queen and rook, given by you or your opponent. Any other handicap can be set up with the Custom position editor.
   - **Your colour**: white, black or random
3. The other player taps **Join a game**. The hosted game appears automatically. If it doesn't, type the IP address shown on the host's screen.

During a game you can drag or tap to move, premove, offer a draw, resign, abort (before both sides have moved), flip the board, and step back through the moves. On a PC, the arrow keys step through moves and **F** flips the board. After the game you can offer a rematch; colours swap each game.

Clocks start once both sides have made their first move, as on lichess. Threefold repetition, the 50-move rule, stalemate and insufficient material all end the game as a draw automatically. If the connection drops, the guest reconnects on its own and the game continues where it left off. If the guest stays away for more than 30 seconds, the host can claim the win.

Board themes (including chess.com-style green and lichess brown), piece sets, sounds, legal-move dots, coordinates, premoves and auto-queen are in **Settings** (gear icon).

## If the game doesn't show up in "Join a game"

- Check both devices are on the same network. A phone on mobile data is not on the hotspot's network; it must be *connected to* the hotspot.
- Type the IP address shown on the host's screen into **Join by IP address**.
- Some routers (guest networks, "AP/client isolation") block devices from talking to each other. A phone hotspot avoids this.
- The hotspot does **not** need mobile data. Android normally sends all traffic over mobile data when the Wi-Fi it is on has no internet. Local Chess detects this and keeps game traffic on the Wi-Fi. If Android asks "This network has no internet access. Stay connected?", choose **Yes / Stay connected**.
- Portable Windows version: when Windows asks about the firewall the first time you host, tick both **Private** and **Public** and click **Allow**.

Ports used: TCP 47474 (game) and UDP 47475/47476 (finding games).

## Building from source

Requires Flutter 3.38+, the Android SDK, and Visual Studio 2022 Build Tools (C++ workload) for Windows.

```
flutter test                      # rules + real network tests
flutter build apk --release       # -> build/app/outputs/flutter-apk/app-release.apk
flutter build windows --release   # -> build/windows/x64/runner/Release/
"%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe" installer\LocalChess.iss   # -> dist/LocalChess-Setup.exe
```

The APK is signed with `android/app/localchess-release.jks` (passwords in `android/key.properties`). **Keep both files safe.** Android only installs an update over an existing install if it is signed with the same key.

### Code map

- `lib/src/models.dart`: time controls, game setup, odds, Chess960, results
- `lib/src/game_controller.dart`: game state, clocks, rules, sync between devices
- `lib/src/net/`: TCP connection with heartbeat, host server, guest with auto-reconnect, UDP discovery
- `lib/src/ui/`: screens (home, host setup, lobby, join, game, board editor, settings)
- `android/.../MainActivity.kt`: keeps the screen on, plays sounds, multicast lock for discovery

Built with [Flutter](https://flutter.dev), lichess' [chessground](https://pub.dev/packages/chessground) board and [dartchess](https://pub.dev/packages/dartchess) rules (GPL-3.0).
