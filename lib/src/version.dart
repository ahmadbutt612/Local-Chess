/// The app's version. Keep in sync with `version:` in pubspec.yaml
/// (test/version_test.dart fails if they differ).
const String kAppVersion = '1.2.1';
const int kAppBuild = 4;

/// GitHub repository the updater reads releases from.
const String kGitHubRepo = 'ahmadbutt612/Local-Chess';

/// Compares dotted version strings numerically: "1.10.0" > "1.9.2".
/// Returns <0, 0 or >0 like [Comparable.compareTo]. Non-numeric parts and
/// suffixes such as "-beta" are ignored.
int compareVersions(String a, String b) {
  List<int> parse(String v) => v
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split(RegExp(r'[-+ ]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parse(a), y = parse(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
