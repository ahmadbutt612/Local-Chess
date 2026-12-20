import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_chess/src/update/updater.dart';
import 'package:local_chess/src/version.dart';

void main() {
  test('pubspec version matches kAppVersion / kAppBuild', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(line.trim(), 'version: $kAppVersion+$kAppBuild');
  });

  test('installer and release script read the same version', () {
    // tool/release.ps1 takes the version from pubspec, so only check it uses it.
    final script = File('tool/release.ps1').readAsStringSync();
    expect(script, contains('pubspec.yaml'));
  });

  test('version comparison', () {
    expect(compareVersions('1.1.0', '1.0.9'), greaterThan(0));
    expect(compareVersions('1.10.0', '1.9.0'), greaterThan(0));
    expect(compareVersions('v2.0', '2.0.0'), 0);
    expect(compareVersions('1.0.0', '1.0.1'), lessThan(0));
    expect(compareVersions('1.2.0-beta', '1.2.0'), 0);
  });

  test('version.json parsing, newer / mandatory', () {
    final info = UpdateInfo.parse({
      'version': '9.0.0',
      'build': 99,
      'minVersion': '99.0.0',
      'notes': ' New stuff ',
      'files': {
        'android': {'name': 'LocalChess.apk', 'size': 10, 'sha256': 'AB'},
        'windows': {'name': 'LocalChess-Setup.exe', 'size': 5, 'sha256': 'cd'},
        'bad': {'name': 1},
      },
    });
    expect(info.isNewer, isTrue);
    expect(info.mandatory, isTrue);
    expect(info.notes, 'New stuff');
    expect(info.files.keys, unorderedEquals(['android', 'windows']));
    expect(info.files['android']!.sha256, 'ab');
    expect(info.downloadUri(info.files['windows']!).toString(),
        'https://github.com/$kGitHubRepo/releases/download/v9.0.0/LocalChess-Setup.exe');

    final same = UpdateInfo.parse({'version': kAppVersion, 'build': kAppBuild});
    expect(same.isNewer, isFalse);
    expect(same.mandatory, isFalse);
    expect(() => UpdateInfo.parse({'notes': 'x'}), throwsFormatException);
  });
}
