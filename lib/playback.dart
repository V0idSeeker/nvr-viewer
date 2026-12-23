// Recorded-video playback for Samsung SRN NVRs, the way iPOLiS mobile does it:
//  1. HTTP (digest auth): /cgi-bin/sdk/system.cgi?msubmenu=mobilesession&action=add -> rnd_skey
//  2. RTSP: rtsp://NVR:558/<channel>/playback/<rnd_skey>
//  3. The start time goes in the PLAY request as "Range: clock=yyyyMMddTHHmmssZ-".
// mpv/ffmpeg can't send a clock Range, so a tiny local proxy rewrites the first PLAY.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

String _md5(String s) => md5.convert(utf8.encode(s)).toString();

/// RFC 2617 digest response (qop=auth when the server asks for it).
String digestResponse({
  required String user,
  required String password,
  required String realm,
  required String nonce,
  required String method,
  required String uri,
  String? qop,
  String nc = '00000001',
  String cnonce = '',
}) {
  final ha1 = _md5('$user:$realm:$password');
  final ha2 = _md5('$method:$uri');
  return qop == null ? _md5('$ha1:$nonce:$ha2') : _md5('$ha1:$nonce:$nc:$cnonce:$qop:$ha2');
}

/// UTC time in the NVR's clock format, e.g. 20261223T085243Z.
String clockTime(DateTime t) {
  final u = t.toUtc();
  String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
  return '${p(u.year, 4)}${p(u.month)}${p(u.day)}T${p(u.hour)}${p(u.minute)}${p(u.second)}Z';
}

/// Rewrites one RTSP request: if it is PLAY, replace any Range header with the clock range.
String rewritePlay(String request, DateTime start) {
  if (!request.startsWith('PLAY ')) return request;
  final lines = request.split('\r\n').where((l) => !l.toLowerCase().startsWith('range:')).toList();
  // request ends with "\r\n\r\n" -> two trailing empty strings; insert before them.
  final end = lines.lastIndexWhere((l) => l.isNotEmpty) + 1;
  lines.insert(end, 'Range: clock=${clockTime(start)}-');
  return lines.join('\r\n');
}

Map<String, String> _parseKv(String body) => {
      for (final m in RegExp(r'^\s*(\w+)\s*=\s*(\S*)', multiLine: true).allMatches(body)) m[1]!: m[2]!,
    };

Future<String> _digestGet(String host, int port, String path, String user, String password) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final uri = Uri.parse('http://$host:$port$path');
    var res = await (await client.getUrl(uri)).close();
    if (res.statusCode == 401) {
      final h = res.headers.value('www-authenticate') ?? '';
      await res.drain<void>();
      String? f(String k) => RegExp('$k="([^"]*)"').firstMatch(h)?.group(1);
      final realm = f('realm') ?? '', nonce = f('nonce') ?? '';
      final qop = (f('qop') ?? '').split(',').map((s) => s.trim()).contains('auth') ? 'auth' : null;
      final cnonce = Random().nextInt(1 << 31).toRadixString(16);
      final resp = digestResponse(
          user: user, password: password, realm: realm, nonce: nonce,
          method: 'GET', uri: path, qop: qop, cnonce: cnonce);
      final req = await client.getUrl(uri);
      req.headers.set('Authorization',
          'Digest username="$user", realm="$realm", nonce="$nonce", uri="$path", response="$resp"'
          '${qop != null ? ', qop=auth, nc=00000001, cnonce="$cnonce"' : ''}');
      res = await req.close();
    }
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    return body;
  } finally {
    client.close(force: true);
  }
}

/// Opens a playback session; returns rnd_skey.
Future<String> openPlaybackSession(String host, int httpPort, String user, String password) async {
  final body = await _digestGet(host, httpPort,
      '/cgi-bin/sdk/system.cgi?msubmenu=mobilesession&action=add&id=${Uri.encodeComponent(user)}&key=12345',
      user, password);
  final kv = _parseKv(body);
  final sk = kv['rnd_skey'];
  if (kv['is_login_ok'] != '1' || sk == null || sk.isEmpty) {
    throw Exception('NVR refused playback session (login_ok=${kv['is_login_ok']})');
  }
  return sk;
}

Future<void> closePlaybackSession(String host, int httpPort, String user, String password, String sk) async {
  try {
    await _digestGet(host, httpPort, '/cgi-bin/sdk/system.cgi?msubmenu=mobilesession&action=del&sid=$sk',
        user, password);
  } catch (_) {}
}

/// Local RTSP proxy: player -> 127.0.0.1:port -> NVR, injecting the clock Range into the first PLAY.
class ClockProxy {
  final String host;
  final int port;
  final DateTime start;
  ServerSocket? _server;
  final _sockets = <Socket>[];

  ClockProxy(this.host, this.port, this.start);

  Future<int> bind() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handle);
    return _server!.port;
  }

  Future<void> _handle(Socket client) async {
    final Socket nvr;
    try {
      nvr = await Socket.connect(host, port, timeout: const Duration(seconds: 10));
    } catch (_) {
      client.destroy();
      return;
    }
    _sockets..add(client)..add(nvr);
    nvr.listen(client.add, onDone: client.destroy, onError: (_) => client.destroy());

    var passthrough = false;
    var buf = <int>[];
    client.listen((data) {
      if (passthrough) return nvr.add(data);
      buf.addAll(data);
      // Requests before the first PLAY are plain text without bodies.
      while (!passthrough) {
        final text = latin1.decode(buf);
        final end = text.indexOf('\r\n\r\n');
        if (end < 0) break;
        var req = text.substring(0, end + 4);
        if (req.startsWith('PLAY ')) {
          req = rewritePlay(req, start);
          passthrough = true;
        }
        nvr.add(latin1.encode(req));
        buf = buf.sublist(end + 4);
      }
      if (passthrough && buf.isNotEmpty) {
        nvr.add(buf);
        buf = [];
      }
    }, onDone: nvr.destroy, onError: (_) => nvr.destroy());
  }

  Future<void> close() async {
    for (final s in _sockets) {
      s.destroy();
    }
    await _server?.close();
  }
}
