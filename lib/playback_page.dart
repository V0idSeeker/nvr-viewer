import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback.dart';

class PlaybackPage extends StatefulWidget {
  final String label;
  final String host;
  final int rtspPort;
  final int httpPort;
  final String user;
  final String password;
  final int channel; // 0-based

  const PlaybackPage({
    super.key,
    required this.label,
    required this.host,
    required this.rtspPort,
    required this.httpPort,
    required this.user,
    required this.password,
    required this.channel,
  });

  @override
  State<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends State<PlaybackPage> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  DateTime _start = DateTime.now().subtract(const Duration(hours: 1));
  Duration _pos = Duration.zero;
  ClockProxy? _proxy;
  String? _session;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    final native = _player.platform as NativePlayer;
    native.setProperty('rtsp-transport', 'tcp');
    native.setProperty('network-timeout', '15');
    _player.stream.position.listen((p) => mounted ? setState(() => _pos = p) : null);
    _player.stream.error.listen((e) => mounted ? setState(() => _error = e) : null);
    _play(_start);
  }

  DateTime get _now => _start.add(_pos);

  Future<void> _teardown() async {
    await _player.stop();
    await _proxy?.close();
    _proxy = null;
    final sk = _session;
    _session = null;
    if (sk != null) {
      closePlaybackSession(widget.host, widget.httpPort, widget.user, widget.password, sk);
    }
  }

  Future<void> _play(DateTime t) async {
    setState(() {
      _loading = true;
      _error = null;
      _start = t;
      _pos = Duration.zero;
    });
    try {
      await _teardown();
      _session = await openPlaybackSession(widget.host, widget.httpPort, widget.user, widget.password);
      _proxy = ClockProxy(widget.host, widget.rtspPort, t);
      final port = await _proxy!.bind();
      final u = Uri.encodeComponent(widget.user), p = Uri.encodeComponent(widget.password);
      await _player.open(Media('rtsp://$u:$p@127.0.0.1:$port/${widget.channel}/playback/$_session'));
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _now,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
    );
    if (d == null || !mounted) return;
    final tm = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_now));
    if (tm == null) return;
    _play(DateTime(d.year, d.month, d.day, tm.hour, tm.minute));
  }

  @override
  void dispose() {
    _teardown();
    _player.dispose();
    super.dispose();
  }

  String _fmt(DateTime t) {
    String p(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)}  ${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
  }

  @override
  Widget build(BuildContext context) {
    Widget jump(String text, Duration d) =>
        TextButton(onPressed: _loading ? null : () => _play(_now.add(d)), child: Text(text));
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text('${widget.label} — recordings')),
      body: Column(children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            InteractiveViewer(maxScale: 5, child: Video(controller: _controller, controls: NoVideoControls)),
            if (_loading) const Center(child: CircularProgressIndicator()),
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Colors.red.shade300)),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: TextButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.calendar_month),
            label: Text(_fmt(_now), style: const TextStyle(fontSize: 18)),
          ),
        ),
        Wrap(alignment: WrapAlignment.center, children: [
          jump('−1 h', const Duration(hours: -1)),
          jump('−5 min', const Duration(minutes: -5)),
          jump('−30 s', const Duration(seconds: -30)),
          StreamBuilder<bool>(
            stream: _player.stream.playing,
            builder: (_, s) => IconButton(
              iconSize: 36,
              icon: Icon((s.data ?? false) ? Icons.pause_circle : Icons.play_circle),
              onPressed: _player.playOrPause,
            ),
          ),
          jump('+30 s', const Duration(seconds: 30)),
          jump('+5 min', const Duration(minutes: 5)),
          jump('+1 h', const Duration(hours: 1)),
        ]),
        const SizedBox(height: 16),
      ]),
    );
  }
}
