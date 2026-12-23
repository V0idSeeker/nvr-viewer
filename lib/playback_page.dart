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


  double? _dragMinutes; // timeline value while the user is dragging

  DateTime get _day => DateTime(_now.year, _now.month, _now.day);

  void _playAt(DateTime t) {
    final now = DateTime.now();
    _play(t.isAfter(now) ? now.subtract(const Duration(seconds: 10)) : t);
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
    );
    if (d == null || !mounted) return;
    _playAt(DateTime(d.year, d.month, d.day, _now.hour, _now.minute));
  }

  Future<void> _pickTime() async {
    final tm = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_now),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (tm == null) return;
    _playAt(DateTime(_now.year, _now.month, _now.day, tm.hour, tm.minute));
  }

  @override
  void dispose() {
    _teardown();
    _player.dispose();
    super.dispose();
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String _hms(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String _date(DateTime t) => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]} ${t.year}';

  String _dayLabel(DateTime d) {
    final today = DateTime.now();
    final diff = DateTime(today.year, today.month, today.day).difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${_days[d.weekday - 1]} ${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final today = DateTime.now();
    final recentDays = [for (var i = 0; i < 7; i++) DateTime(today.year, today.month, today.day - i)];
    final minutes = _dragMinutes ?? (_now.hour * 60 + _now.minute + _now.second / 60);
    final dragTime = _day.add(Duration(minutes: minutes.round()));

    Widget jump(IconData icon, String tip, Duration d) => IconButton(
          tooltip: tip,
          icon: Icon(icon),
          onPressed: _loading ? null : () => _playAt(_now.add(d)),
        );

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text('${widget.label} · Recordings')),
      body: Column(children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            InteractiveViewer(maxScale: 5, child: Video(controller: _controller, controls: NoVideoControls)),
            // Time overlay (the NVR does not burn a timestamp into the video).
            Positioned(
              left: 12,
              top: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_hms(_now),
                      style: const TextStyle(
                          color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()])),
                  Text(_date(_now), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ]),
              ),
            ),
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
        Material(
          color: scheme.surfaceContainer,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                // Day selector
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final d in recentDays)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(_dayLabel(d)),
                          selected: d == _day,
                          onSelected: (_) => _playAt(DateTime(d.year, d.month, d.day, _now.hour, _now.minute)),
                        ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.calendar_month, size: 18),
                      label: const Text('Other day'),
                      onPressed: _pickDay,
                    ),
                  ]),
                ),
                const SizedBox(height: 4),
                // 24 h timeline
                Row(children: [
                  TextButton(
                    onPressed: _pickTime,
                    child: Text(_dragMinutes != null ? _hms(dragTime) : _hms(_now),
                        style: const TextStyle(fontSize: 16, fontFeatures: [FontFeature.tabularFigures()])),
                  ),
                  Expanded(
                    child: Slider(
                      value: minutes.clamp(0, 1439),
                      min: 0,
                      max: 1439,
                      divisions: 1439,
                      label: '${_two(dragTime.hour)}:${_two(dragTime.minute)}',
                      onChanged: (v) => setState(() => _dragMinutes = v),
                      onChangeEnd: (v) {
                        setState(() => _dragMinutes = null);
                        _playAt(_day.add(Duration(minutes: v.round())));
                      },
                    ),
                  ),
                ]),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    for (final h in ['00', '06', '12', '18', '24'])
                      Text(h, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                  ]),
                ),
                // Jump + play controls
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  jump(Icons.keyboard_double_arrow_left, '−1 h', const Duration(hours: -1)),
                  jump(Icons.fast_rewind, '−5 min', const Duration(minutes: -5)),
                  jump(Icons.replay_30, '−30 s', const Duration(seconds: -30)),
                  StreamBuilder<bool>(
                    stream: _player.stream.playing,
                    builder: (_, s) => IconButton.filled(
                      iconSize: 32,
                      icon: Icon((s.data ?? false) ? Icons.pause : Icons.play_arrow),
                      onPressed: _player.playOrPause,
                    ),
                  ),
                  jump(Icons.forward_30, '+30 s', const Duration(seconds: 30)),
                  jump(Icons.fast_forward, '+5 min', const Duration(minutes: 5)),
                  jump(Icons.keyboard_double_arrow_right, '+1 h', const Duration(hours: 1)),
                ]),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
