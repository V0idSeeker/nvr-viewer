import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ddns.dart';
import 'playback_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(MaterialApp(
    title: 'NVR Viewer',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.dark,
    darkTheme: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
    home: const HomePage(),
  ));
}

// ---------------------------------------------------------------- settings

class Settings {
  String ddnsId;
  String manualHost; // optional plain IP that overrides DDNS (e.g. 192.168.1.150); ignored if not an IP
  String user;
  String password;
  int port;
  int httpPort; // NVR web port, used to open recording-playback sessions
  int camCount;
  int columns; // grid is columns x columns per page

  Settings({
    this.ddnsId = 'mounir2027',
    this.manualHost = '',
    this.user = 'admin',
    this.password = '',
    this.port = 558,
    this.httpPort = 80,
    this.camCount = 4,
    this.columns = 2,
  });

  static const _secure = FlutterSecureStorage();

  static Future<Settings> load() async {
    final p = await SharedPreferences.getInstance();
    return Settings(
      ddnsId: p.getString('ddnsId') ?? 'mounir2027',
      manualHost: p.getString('manualHost') ?? '',
      user: p.getString('user') ?? 'admin',
      password: await _secure.read(key: 'password') ?? '',
      port: p.getInt('port') ?? 558,
      httpPort: p.getInt('httpPort') ?? 80,
      camCount: p.getInt('camCount') ?? 4,
      columns: p.getInt('columns') ?? 2,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('ddnsId', ddnsId);
    await p.setString('manualHost', manualHost);
    await p.setString('user', user);
    await p.setInt('port', port);
    await p.setInt('httpPort', httpPort);
    await p.setInt('camCount', camCount);
    await p.setInt('columns', columns);
    await _secure.write(key: 'password', value: password);
  }

  String url(String host, int ch) =>
      rtspUrl(host: host, port: port, user: user, password: password, channel: ch);
}

// ---------------------------------------------------------------- home

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Settings? _s;
  String? _host;
  String _status = 'Loading…';
  int _reload = 0; // bump to recreate players

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final s = await Settings.load();
    setState(() => _s = s);
    if (s.password.isEmpty) {
      await _openSettings();
    } else {
      await _resolve();
    }
  }

  Future<void> _resolve() async {
    final s = _s!;
    final prefs = await SharedPreferences.getInstance();
    if (isIPv4(s.manualHost)) {
      setState(() {
        _host = s.manualHost.trim();
        _status = 'Local IP override: $_host';
        _reload++;
      });
      return;
    }
    setState(() => _status = 'Looking up ${s.ddnsId}…');
    String? ip;
    try {
      ip = await lookupDdnsIp(s.ddnsId);
    } catch (_) {}
    if (ip != null) {
      await prefs.setString('lastIp', ip);
      setState(() {
        _host = ip;
        _status = 'DDNS ${s.ddnsId} → $ip';
        _reload++;
      });
    } else {
      final last = prefs.getString('lastIp');
      setState(() {
        _host = last;
        _status = last == null
            ? 'DDNS lookup failed, no saved IP'
            : 'DDNS lookup failed, using last IP $last';
        _reload++;
      });
    }
  }

  Future<void> _openSettings() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SettingsPage(settings: _s!)),
    );
    if (changed == true) await _resolve();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final host = _host;
    final perPage = s == null ? 4 : s.columns * s.columns;
    final pages = s == null ? 0 : (s.camCount / perPage).ceil();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cameras'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(20),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(_status, style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: s == null ? null : _resolve),
          IconButton(icon: const Icon(Icons.settings), onPressed: s == null ? null : _openSettings),
        ],
      ),
      body: (s == null || host == null)
          ? Center(child: Text(_status))
          : PageView.builder(
              key: ValueKey(_reload),
              itemCount: pages,
              itemBuilder: (_, page) {
                final first = page * perPage;
                final count = (s.camCount - first).clamp(0, perPage);
                return GridView.count(
                  crossAxisCount: s.columns,
                  childAspectRatio: 16 / 9,
                  padding: const EdgeInsets.all(2),
                  mainAxisSpacing: 2,
                  crossAxisSpacing: 2,
                  children: [
                    for (var i = 0; i < count; i++)
                      CamTile(
                        key: ValueKey('$_reload-${first + i}'),
                        label: 'Cam ${first + i + 1}',
                        url: s.url(host, first + i),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => FullscreenCam(
                            label: 'Cam ${first + i + 1}',
                            url: s.url(host, first + i),
                            recordings: () => PlaybackPage(
                              label: 'Cam ${first + i + 1}',
                              host: host,
                              rtspPort: s.port,
                              httpPort: s.httpPort,
                              user: s.user,
                              password: s.password,
                              channel: first + i,
                            ),
                          ),
                        )),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------- player

Player _rtspPlayer(String url) {
  final player = Player();
  final native = player.platform as NativePlayer;
  // TCP is far more reliable than UDP over mobile networks / NAT.
  native.setProperty('rtsp-transport', 'tcp');
  native.setProperty('network-timeout', '15');
  player.setVolume(0);
  player.open(Media(url));
  return player;
}

class CamTile extends StatefulWidget {
  final String label;
  final String url;
  final VoidCallback onTap;
  const CamTile({super.key, required this.label, required this.url, required this.onTap});
  @override
  State<CamTile> createState() => _CamTileState();
}

class _CamTileState extends State<CamTile> {
  late final Player _player = _rtspPlayer(widget.url);
  late final VideoController _controller = VideoController(_player);

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(fit: StackFit.expand, children: [
        Container(color: Colors.black),
        Video(controller: _controller, controls: NoVideoControls),
        _Status(player: _player),
        Positioned(
          left: 4,
          top: 2,
          child: Text(widget.label,
              style: const TextStyle(color: Colors.white, fontSize: 12, shadows: [Shadow(blurRadius: 3)])),
        ),
      ]),
    );
  }
}

class _Status extends StatelessWidget {
  final Player player;
  const _Status({required this.player});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<String>(
      stream: player.stream.error,
      builder: (_, err) => StreamBuilder<int?>(
        stream: player.stream.width,
        builder: (_, w) {
          if ((w.data ?? 0) > 0) return const SizedBox.shrink();
          if (err.hasData) {
            return Center(
                child: Text('No video', style: TextStyle(color: Colors.red.shade300, fontSize: 12)));
          }
          return const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)));
        },
      ),
    );
  }
}

class FullscreenCam extends StatefulWidget {
  final String label;
  final String url;
  final Widget Function() recordings;
  const FullscreenCam({super.key, required this.label, required this.url, required this.recordings});
  @override
  State<FullscreenCam> createState() => _FullscreenCamState();
}

class _FullscreenCamState extends State<FullscreenCam> {
  late final Player _player = _rtspPlayer(widget.url);
  late final VideoController _controller = VideoController(_player);

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Stack(fit: StackFit.expand, children: [
          InteractiveViewer(
            maxScale: 5,
            child: Video(controller: _controller, controls: NoVideoControls),
          ),
          _Status(player: _player),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Text(widget.label, style: const TextStyle(color: Colors.white)),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.history),
                label: const Text('Recordings'),
                onPressed: () async {
                  await _player.stop(); // free bandwidth while watching recordings
                  if (!context.mounted) return;
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => widget.recordings()));
                  if (mounted) _player.open(Media(widget.url));
                },
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- settings page

class SettingsPage extends StatefulWidget {
  final Settings settings;
  const SettingsPage({super.key, required this.settings});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final s = widget.settings;
  late final _ddns = TextEditingController(text: s.ddnsId);
  late final _host = TextEditingController(text: s.manualHost);
  late final _user = TextEditingController(text: s.user);
  late final _pass = TextEditingController(text: s.password);
  late final _port = TextEditingController(text: '${s.port}');
  late final _httpPort = TextEditingController(text: '${s.httpPort}');
  late final _cams = TextEditingController(text: '${s.camCount}');
  late int _cols = s.columns;

  Future<void> _save() async {
    s
      ..ddnsId = _ddns.text.trim()
      ..manualHost = _host.text.trim()
      ..user = _user.text.trim()
      ..password = _pass.text
      ..port = int.tryParse(_port.text) ?? 558
      ..httpPort = int.tryParse(_httpPort.text) ?? 80
      ..camCount = (int.tryParse(_cams.text) ?? 4).clamp(1, 64)
      ..columns = _cols;
    await s.save();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Widget field(String label, TextEditingController c,
            {bool obscure = false, TextInputType? type, String? hint}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            obscureText: obscure,
            keyboardType: type,
            decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: const [
          Center(
            child: Padding(
              padding: EdgeInsets.only(right: 16),
              child: Text('v${String.fromEnvironment('APP_VERSION', defaultValue: 'dev')}'),
            ),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        field('Hanwha DDNS Product ID', _ddns),
        field('Local IP override (leave empty)', _host,
            hint: 'only a plain IP, e.g. 192.168.1.150 — otherwise DDNS is used'),
        field('NVR user', _user),
        field('NVR password', _pass, obscure: true),
        field('RTSP port', _port, type: TextInputType.number),
        field('HTTP port (recordings)', _httpPort, type: TextInputType.number),
        field('Number of cameras', _cams, type: TextInputType.number),
        Row(children: [
          const Text('Grid per page:  '),
          DropdownButton<int>(
            value: _cols,
            items: const [
              DropdownMenuItem(value: 1, child: Text('1 × 1')),
              DropdownMenuItem(value: 2, child: Text('2 × 2')),
              DropdownMenuItem(value: 3, child: Text('3 × 3')),
              DropdownMenuItem(value: 4, child: Text('4 × 4')),
            ],
            onChanged: (v) => setState(() => _cols = v ?? 2),
          ),
        ]),
        const SizedBox(height: 24),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ]),
    );
  }
}
