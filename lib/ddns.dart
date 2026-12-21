import 'package:http/http.dart' as http;

// The Hanwha DDNS page answers with <meta http-equiv="refresh" content="0;url=http://IP:PORT"/>.
final _ipRe = RegExp(r'url=https?://(\d{1,3}(?:\.\d{1,3}){3})');

String? parseDdnsIp(String html) => _ipRe.firstMatch(html)?.group(1);

bool isIPv4(String s) {
  final parts = s.trim().split('.');
  return parts.length == 4 &&
      parts.every((p) => RegExp(r'^\d{1,3}$').hasMatch(p) && int.parse(p) <= 255);
}

Future<String?> lookupDdnsIp(String productId) async {
  final uri = Uri.parse(
      'https://ddns.hanwha-security.com/${Uri.encodeComponent(productId)}');
  final res = await http.get(uri).timeout(const Duration(seconds: 15));
  return parseDdnsIp(res.body);
}

String rtspUrl({
  required String host,
  required int port,
  required String user,
  required String password,
  required int channel, // 0-based
}) =>
    'rtsp://${Uri.encodeComponent(user)}:${Uri.encodeComponent(password)}'
    '@$host:$port/LiveChannel/$channel/media.smp';
