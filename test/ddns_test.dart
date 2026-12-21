import 'package:flutter_test/flutter_test.dart';
import 'package:nvr_viewer/ddns.dart';

void main() {
  test('parses IP from Hanwha DDNS redirect page', () {
    const html = '<script>function f_alert_nodata(){alert("IP is not registered.");}</script>'
        '<meta http-equiv="refresh" content="0;url=http://197.114.168.2:80"/>';
    expect(parseDdnsIp(html), '197.114.168.2');
  });

  test('returns null when device not registered', () {
    expect(parseDdnsIp('<script>alert("IP is not registered.")</script>'), isNull);
  });

  test('isIPv4 accepts only plain IPv4 addresses', () {
    expect(isIPv4('192.168.1.150'), isTrue);
    expect(isIPv4(' 10.0.0.1 '), isTrue);
    expect(isIPv4('ddns.hanwha-security.com/mounir2027'), isFalse);
    expect(isIPv4('256.1.1.1'), isFalse);
    expect(isIPv4(''), isFalse);
  });

  test('builds RTSP url with encoded credentials', () {
    expect(
      rtspUrl(host: '1.2.3.4', port: 558, user: 'admin', password: 'p@ss:1', channel: 2),
      'rtsp://admin:p%40ss%3A1@1.2.3.4:558/LiveChannel/2/media.smp',
    );
  });
}
