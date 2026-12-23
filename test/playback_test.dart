import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_viewer/playback.dart';

void main() {
  test('digest matches RFC 2617 example', () {
    expect(
      digestResponse(
        user: 'Mufasa', password: 'Circle Of Life', realm: 'testrealm@host.com',
        nonce: 'dcd98b7102dd2f0e8b11d0f600bfb0c093', method: 'GET', uri: '/dir/index.html',
        qop: 'auth', nc: '00000001', cnonce: '0a4f113b'),
      '6629fae49393a05397450978507c4ef1',
    );
  });

  test('parseRawResponse tolerates bad header names and chunked bodies', () {
    final plain = parseRawResponse(latin1.encode(
        'HTTP/1.1 200 OK\r\nBad Header Name: x\r\nContent-Type: text/plain\r\n\r\nid = admin\r\nrnd_skey = 42\r\n'));
    expect(plain.status, 200);
    expect(plain.headers['bad header name'], 'x');
    expect(plain.body, contains('rnd_skey = 42'));

    // NVR CGI style: CRLF server headers, then its own header and a bare "\n\n".
    final nvr = parseRawResponse(latin1.encode(
        'HTTP/1.1 200 OK\r\nServer: lighttpd/1.4.32\r\nContent-type: text/plain\n\n'
        'id = admin\nrnd_skey = 2006605376\nis_login_ok = 1\n'));
    expect(nvr.status, 200);
    expect(nvr.body, startsWith('id = admin'));
    expect(nvr.raw, contains('is_login_ok = 1'));

    final chunked = parseRawResponse(latin1.encode(
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nrnd_s\r\n9\r\nkey = 42\n\r\n0\r\n\r\n'));
    expect(chunked.body, 'rnd_skey = 42\n');
  });

  test('filterSdpResponse keeps only the H264 track of the NVR playback SDP', () {
    const sdp = 'v=0\r\ni=\r\no=- 1 2 IN IP4 192.168.1.70\r\ns=Media Presentation\r\nc=IN IP4 0.0.0.0\r\n'
        'b=AS:0\r\nt=0 0\r\na=control:*\r\na=range:npt=now-\r\n'
        'm=video 0 RTP/AVP 98\r\nb=AS:500\r\na=rtpmap:98 H264/90000\r\na=control:track1\r\n'
        'm=video 0 RTP/AVP 26\r\nb=AS:500\r\na=rtpmap:26 JPEG/90000\r\na=control:track2\r\n'
        'm=audio 0 RTP/AVP 0\r\nb=AS:500\r\na=control:track3\r\na=rtpmap:0 PCMU/8000/1\r\n';
    final msg = 'RTSP/1.0 200 OK\r\nCSeq: 7\r\nContent-Type: application/sdp\r\n'
        'Content-Length: ${sdp.length}\r\n\r\n$sdp';
    final out = filterSdpResponse(msg);
    final body = out.substring(out.indexOf('\r\n\r\n') + 4);
    expect(body, contains('a=control:track1'));
    expect(body, isNot(contains('track2')));
    expect(body, isNot(contains('track3')));
    expect(body, contains('a=control:*'));
    expect(out, contains('Content-Length: ${body.length}\r\n'));
    expect(body, endsWith('\r\n'));
  });

  test('clockTime formats UTC like iPOLiS', () {
    expect(clockTime(DateTime.utc(2026, 12, 23, 8, 52, 43)), '20261223T085243Z');
  });

  test('rewritePlay replaces Range only on PLAY', () {
    final start = DateTime.utc(2026, 12, 23, 8, 0, 0);
    const play = 'PLAY rtsp://h/0/playback/1 RTSP/1.0\r\nCSeq: 4\r\nRange: npt=0.000-\r\n\r\n';
    expect(rewritePlay(play, start),
        'PLAY rtsp://h/0/playback/1 RTSP/1.0\r\nCSeq: 4\r\n'
        'Range: clock=20261223T080000Z-20261224T080000Z\r\nOverlap: 0\r\nScale: 1\r\n\r\n');
    const setup = 'SETUP rtsp://h/0 RTSP/1.0\r\nCSeq: 3\r\n\r\n';
    expect(rewritePlay(setup, start), setup);
  });

  test('ClockProxy forwards requests and rewrites the first PLAY', () async {
    final nvr = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final received = StringBuffer();
    final gotPlay = Completer<void>();
    nvr.listen((s) => s.listen((d) {
          received.write(latin1.decode(d));
          if (received.toString().contains('PLAY') && !gotPlay.isCompleted) gotPlay.complete();
          s.add(latin1.encode('RTSP/1.0 200 OK\r\nCSeq: 1\r\n\r\n'));
        }));

    final proxy = ClockProxy('127.0.0.1', nvr.port, DateTime.utc(2026, 1, 2, 3, 4, 5));
    final port = await proxy.bind();
    final client = await Socket.connect('127.0.0.1', port);
    final replies = StringBuffer();
    client.listen((d) => replies.write(latin1.decode(d)));
    client.add(latin1.encode('DESCRIBE rtsp://x/0/playback RTSP/1.0\r\nCSeq: 2\r\n\r\n'
        'PLAY rtsp://x/0/playback RTSP/1.0\r\nCSeq: 3\r\nRange: npt=0.000-\r\n\r\n'));
    await gotPlay.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(received.toString(), contains('DESCRIBE rtsp://x/0/playback'));
    expect(received.toString(), contains('Range: clock=20260102T030405Z-20260103T030405Z'));
    expect(received.toString(), contains('Scale: 1'));
    expect(received.toString(), isNot(contains('npt=')));
    expect(replies.toString(), contains('RTSP/1.0 200 OK'));

    client.destroy();
    await proxy.close();
    await nvr.close();
  });
}
