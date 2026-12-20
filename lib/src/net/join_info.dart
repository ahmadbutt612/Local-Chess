import 'connection.dart';

/// What a host's QR code contains: where to connect and the join code.
///
/// Format: `localchess://join?ip=192.168.43.1,10.0.0.5&port=47474&code=4821&name=Ali&v=1`
/// (several addresses when the host is on more than one network; the joiner
/// tries them in turn).
class JoinInfo {
  JoinInfo({
    required this.hosts,
    this.port = kGamePort,
    this.code,
    this.name,
  });

  final List<String> hosts;
  final int port;
  final String? code;
  final String? name;

  String toUri() => Uri(
        scheme: 'localchess',
        host: 'join',
        queryParameters: {
          'ip': hosts.join(','),
          'port': '$port',
          if (code != null && code!.isNotEmpty) 'code': code!,
          if (name != null && name!.isNotEmpty) 'name': name!,
          'v': '$kProtocolVersion',
        },
      ).toString();

  static final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

  /// Reads a scanned QR code / opened link. Returns null if it isn't a Local
  /// Chess join code.
  static JoinInfo? parse(String text) {
    final t = text.trim();
    final Uri uri;
    try {
      uri = Uri.parse(t);
    } catch (_) {
      return null;
    }
    if (uri.scheme != 'localchess' || uri.host != 'join') return null;
    final q = uri.queryParameters;
    final hosts = (q['ip'] ?? '')
        .split(',')
        .map((h) => h.trim())
        .where((h) => _ipv4.hasMatch(h))
        .take(8)
        .toList();
    if (hosts.isEmpty) return null;
    final port = int.tryParse(q['port'] ?? '') ?? kGamePort;
    if (port <= 0 || port > 65535) return null;
    final code = q['code'];
    return JoinInfo(
      hosts: hosts,
      port: port,
      code: code != null && RegExp(r'^\d{4}$').hasMatch(code) ? code : null,
      name: q['name'],
    );
  }

  /// Puts addresses on the same /24 network as one of ours first: those are
  /// the ones likely to work from this device.
  static Future<List<String>> orderForThisDevice(List<String> hosts) async {
    final mine = (await lanAddresses())
        .map((a) => a.address.substring(0, a.address.lastIndexOf('.')))
        .toSet();
    int score(String h) => mine.contains(h.substring(0, h.lastIndexOf('.'))) ? 0 : 1;
    final sorted = List.of(hosts);
    // Stable: keeps the host's own preference order within each group.
    final indexed = [for (var i = 0; i < sorted.length; i++) (i, sorted[i])];
    indexed.sort((a, b) {
      final d = score(a.$2) - score(b.$2);
      return d != 0 ? d : a.$1 - b.$1;
    });
    return [for (final e in indexed) e.$2];
  }
}
