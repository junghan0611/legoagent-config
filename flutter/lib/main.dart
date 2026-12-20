/// legoagent — Pybricks Hub 폰 BLE 리모컨
///
/// 역할 분리 (flutter/README.md "역할 분리" 섹션):
///   Pybricks Code = 펌웨어/프로그램 설치 도구
///   Flutter App   = START + WRITE_STDIN 리모컨
///
/// **이 앱은 업로드를 모른다.** Pybricks Code에서 slot 0을 선택해 main.py를
/// Run하고, 허브를 정상 종료해 저장한다. CLI RAM 실행과 웹앱 저장은 구분한다.
/// 폰은 저장된 프로그램을 START하고 줄 명령만 보낸다.
///
/// 안전장치:
///   - 앱이 background/hidden/inactive로 가면 자동 `drv stp`
///   - Drive pad: 누름 = 방향 명령, 뗌 = `drv stp` (deadman)
///   - dispose 시에도 best-effort `drv stp`
///
/// 상태 상호작용 (바론이가 좋아하는 부분):
///   - notify 구독으로 `main.py`의 emit() stdout 라인을 받는다 (event 0x01)
///   - 배터리는 **자동 폴링 없음** — Refresh 버튼을 누르면 'bat' 한 번 보낸다
///     (자동화는 어른의 리듬이고, 아이는 누르고 응답이 오는 흐름에 감동한다)
///   - 마지막 허브 라인을 화면에 노출 (오타·에러도 바로 보인다)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'build_info.dart';
import 'hub_startup.dart';

const pybricksServiceUuid = 'c5f50001-8280-46da-89f4-6d8051e4aeef';
const pybricksCommandEventUuid = 'c5f50002-8280-46da-89f4-6d8051e4aeef';

// 첫 실행은 라이트. 필요하면 스캔/설정에서 다크로 전환한다.
final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.light);

void _toggleTheme() {
  themeNotifier.value = themeNotifier.value == ThemeMode.dark
      ? ThemeMode.light
      : ThemeMode.dark;
}

void main() {
  runApp(const LegoAgentApp());
}

class LegoAgentApp extends StatelessWidget {
  const LegoAgentApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, mode, _) {
        return MaterialApp(
          title: '레고 리모컨',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            colorSchemeSeed: Colors.deepPurple,
            useMaterial3: true,
            brightness: Brightness.light,
          ),
          darkTheme: ThemeData(
            colorSchemeSeed: Colors.deepPurple,
            useMaterial3: true,
            brightness: Brightness.dark,
          ),
          themeMode: mode,
          home: const HomeScreen(),
        );
      },
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.testSend,
    this.testMtu = 23,
    this.testReady = true,
  });

  /// 하드웨어 없이 위젯과 명령 경계를 검증한다.
  final Future<void> Function(String line)? testSend;
  final int testMtu;
  final bool testReady;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  String _status = 'idle — Scan을 눌러 Pybricks Hub 찾기';
  bool _scanning = false;
  final List<ScanResult> _results = [];
  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _commandEvent;
  int? _mtu;
  String _lastWrite = '';
  HubStartup? _startup;
  Future<void> _writeTail = Future<void>.value();
  bool _disconnecting = false;
  bool get _ready =>
      widget.testSend != null ? widget.testReady : (_startup?.ready ?? false);

  // Hub state — 수동 bat 조회 + emit() 라인
  int? _batteryMv;
  int? _batteryMa;
  DateTime? _batteryAt;
  String _lastHubLine = '';
  final _textController = TextEditingController();
  String? _textError;
  VoidCallback? _refreshSettings;
  ({bool landscape, bool wide})? _controlLayout;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    final layout = (landscape: landscape, wide: landscape && size.width >= 600);
    if (_controlLayout != null &&
        _controlLayout != layout &&
        (_connectedDevice != null || widget.testSend != null)) {
      // 화면 재배치로 누르던 버튼이 사라지면 제스처 종료를 기다리지 않는다.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _emergencyStop();
      });
    }
    _controlLayout = layout;
  }

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<bool>? _scanningSub;
  StreamSubscription<List<int>>? _notifySub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scanningSub = FlutterBluePlus.isScanning.listen((v) {
      if (mounted) setState(() => _scanning = v);
    });
  }

  @override
  void dispose() {
    // 콜백이 전달될 때의 best-effort stop. 강제 종료까지 보장하지 않는다.
    _emergencyStop();
    _startup?.close();
    WidgetsBinding.instance.removeObserver(this);
    _scanSub?.cancel();
    _connSub?.cancel();
    _scanningSub?.cancel();
    _notifySub?.cancel();
    _textController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 앱이 화면에서 벗어나면 즉시 stop — 바론이 휴대폰 떨어뜨려도 차가 멈춘다.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _emergencyStop();
    }
  }

  // ---- Permissions ----

  Future<bool> _ensurePermissions() async {
    if (!Platform.isAndroid) return true;
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
    final ok =
        (statuses[Permission.bluetoothScan]?.isGranted ?? false) &&
        (statuses[Permission.bluetoothConnect]?.isGranted ?? false);
    if (!ok && mounted) {
      setState(() => _status = '권한 거부됨 — 시스템 설정 → legoagent → Bluetooth 허용');
    }
    return ok;
  }

  // ---- Scan/Connect ----

  Future<void> _startScan() async {
    if (!await _ensurePermissions() || !mounted || _startup != null) return;
    final adapterState = await FlutterBluePlus.adapterState.first;
    if (!mounted || _startup != null) return;
    if (adapterState != BluetoothAdapterState.on) {
      setState(() => _status = 'BLE OFF — 시스템 설정에서 Bluetooth 켜기');
      return;
    }
    setState(() {
      _status = 'scanning…';
      _results.clear();
    });
    _scanSub?.cancel();
    _scanSub = FlutterBluePlus.onScanResults.listen((results) {
      if (!mounted) return;
      setState(() {
        _results
          ..clear()
          ..addAll(results);
      });
    });
    try {
      await FlutterBluePlus.startScan(
        withServices: [Guid(pybricksServiceUuid)],
        timeout: const Duration(seconds: 10),
      );
      if (mounted && _startup == null) {
        setState(
          () => _status = _results.isEmpty
              ? '스캔 완료 — Hub 미발견. 허브 켜고 노트북 BLE 끊었는지 확인'
              : '스캔 완료 — 목록에서 Hub 선택',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'scan error: $e');
    }
  }

  Future<void> _connect(BluetoothDevice device) async {
    // Double taps and late callbacks cannot replace the current BLE session.
    if (_startup != null) return;
    late final HubStartup session;
    bool current() => mounted && identical(_startup, session);
    session = HubStartup(
      onChanged: () {
        if (!current()) return;
        setState(() {});
        _refreshSettings?.call();
      },
      onLine: (line) {
        if (current()) _onHubLine(line);
      },
    );
    setState(() {
      _startup = session;
      _status = 'connecting → ${_displayName(device)} …';
    });
    try {
      await FlutterBluePlus.stopScan();
      if (!current()) return;
      await device.connect(timeout: const Duration(seconds: 15));
      if (!current()) {
        await device.disconnect();
        return;
      }
      _connSub = device.connectionState.listen((state) {
        if (current() && state == BluetoothConnectionState.disconnected) {
          _endConnection(session, '연결 끊김 — Hub를 다시 선택하세요');
        }
      });
      final mtu = await device.requestMtu(247);
      if (!current()) return;
      final services = await device.discoverServices();
      if (!current()) return;
      final svc = services.firstWhere(
        (s) => s.uuid.toString().toLowerCase() == pybricksServiceUuid,
        orElse: () => throw StateError('Pybricks service not found'),
      );
      final char = svc.characteristics.firstWhere(
        (c) => c.uuid.toString().toLowerCase() == pybricksCommandEventUuid,
        orElse: () =>
            throw StateError('command/event characteristic not found'),
      );
      // Subscribe before enabling notifications, without the plugin's cached value.
      _notifySub = char.onValueReceived.listen((bytes) {
        if (current()) session.onNotify(bytes);
      });
      if (!await char.setNotifyValue(true)) {
        throw StateError('Pybricks notify not enabled');
      }
      if (!current()) return;
      setState(() {
        _connectedDevice = device;
        _commandEvent = char;
        _mtu = mtu;
      });
      await session.start(
        (bytes, dispatch) => _writeCommand(
          bytes,
          'START slot 0',
          fail: true,
          allowed: () => !_disconnecting && dispatch(),
        ),
      );
      // Hub OK / Battery remain manual actions.
    } catch (e) {
      if (!current()) return;
      try {
        await device.disconnect();
      } catch (_) {}
      if (current()) _endConnection(session, 'connect error: $e');
    }
  }

  Future<void> _disconnect() async {
    final session = _startup;
    final device = _connectedDevice;
    if (session == null || device == null || _disconnecting) return;
    setState(() => _disconnecting = true);
    await _emergencyStop();
    if (!mounted || !identical(_startup, session)) return;
    try {
      await device.disconnect();
      if (mounted && identical(_startup, session)) {
        _endConnection(session, '연결 해제 — Hub를 다시 선택하세요');
      }
    } catch (e) {
      if (mounted && identical(_startup, session)) {
        setState(() {
          _disconnecting = false;
          _lastWrite = '연결 해제 실패: $e';
        });
        _refreshSettings?.call();
      }
    }
  }

  void _endConnection(HubStartup session, String status) {
    session.close();
    _notifySub?.cancel();
    _notifySub = null;
    _connSub?.cancel();
    _connSub = null;
    setState(() {
      _startup = null;
      _disconnecting = false;
      _status = status;
      _commandEvent = null;
      _connectedDevice = null;
      _mtu = null;
      _lastWrite = '';
      _batteryMv = null;
      _batteryMa = null;
      _batteryAt = null;
      _lastHubLine = '';
    });
    _refreshSettings?.call();
  }

  // ---- Notify (hub → app) ----

  void _onHubLine(String line) {
    if (!mounted) return;
    if (line.startsWith('tlm bat ')) {
      // "tlm bat v=7800 i=200" — Pybricks PrimeHub.battery: voltage(mV), current(mA)
      int? mv;
      int? ma;
      for (final tok in line.split(' ')) {
        if (tok.startsWith('v=')) mv = int.tryParse(tok.substring(2));
        if (tok.startsWith('i=')) ma = int.tryParse(tok.substring(2));
      }
      setState(() {
        _batteryMv = mv;
        _batteryMa = ma;
        _batteryAt = DateTime.now();
      });
      _refreshSettings?.call();
      return;
    }
    setState(() => _lastHubLine = line);
    _refreshSettings?.call();
  }

  String _displayName(BluetoothDevice d) =>
      d.platformName.isEmpty ? '(unnamed)' : d.platformName;

  // ---- Write helpers ----

  Future<void> _writeCommand(
    List<int> bytes,
    String label, {
    bool fail = false,
    bool Function()? allowed,
  }) async {
    final char = _commandEvent;
    final session = _startup;
    if (char == null) {
      if (fail) throw StateError('command/event characteristic not ready');
      return;
    }
    void report(String message) {
      if (!mounted || !identical(_startup, session)) return;
      setState(() => _lastWrite = message);
      _refreshSettings?.call();
    }

    // Check again at dispatch, not just before queueing, so a command from
    // an old screen/connection cannot reach a newly selected hub.
    final task = _writeTail.then((_) async {
      if (!identical(_startup, session) || !(allowed?.call() ?? true)) return;
      try {
        await char.write(bytes, withoutResponse: false, timeout: fail ? 4 : 15);
        report('✓ $label');
      } catch (e) {
        report('✗ $label: $e');
        if (fail) rethrow;
      }
    });
    _writeTail = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  List<int> _lineBytes(String line) => [0x06, ...utf8.encode('$line\n')];

  Future<void> _manualHubOk() async {
    if (_ready) return _writeLine('hub info');
    final session = _startup;
    if (_disconnecting || session == null) return;
    await session.check(
      (dispatch) => _writeCommand(
        _lineBytes('hub info'),
        'hub info',
        fail: true,
        allowed: () => !_disconnecting && dispatch(),
      ),
    );
  }

  Future<void> _writeLine(String line) async {
    final stop = line == 'drv stp' || line == 'aux stp';
    bool allowed() => stop || (_ready && !_disconnecting);
    if (!allowed()) return;
    if (widget.testSend != null) {
      await widget.testSend!(line);
      return;
    }
    await _writeCommand(
      _lineBytes(line),
      line,
      allowed: () => stop || (mounted && allowed()),
    );
  }

  Future<void> _emergencyStop() async {
    // 준비 확인은 구동만 막는다. BLE가 열려 있으면 정지는 항상 시도한다.
    if (_commandEvent == null && widget.testSend == null) return;
    final session = _startup;
    final send = widget.testSend;
    // 정지를 시작한 세션에만, 각각의 완전한 줄을 별도 패킷으로 보낸다.
    for (final line in ['drv stp', 'aux stp']) {
      if (!identical(_startup, session)) return;
      try {
        if (send != null) {
          await send(line);
        } else {
          await _writeCommand(_lineBytes(line), line);
        }
      } catch (_) {
        // 하나가 실패해도 다른 모터 정지는 계속 시도한다.
      }
    }
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    return _connectedDevice == null && widget.testSend == null
        ? _buildScanScaffold(context)
        : _buildConnectedScaffold(context);
  }

  // 연결 전: Scan / 결과 목록만. 사용자에게 보여줄 게 없을 때 군더더기를 줄인다.
  Widget _buildScanScaffold(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('레고 리모컨'),
        actions: [
          IconButton(
            icon: Icon(
              themeNotifier.value == ThemeMode.dark
                  ? Icons.light_mode
                  : Icons.dark_mode,
            ),
            tooltip: '테마 전환 (다크/라이트)',
            onPressed: _toggleTheme,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _status,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: !_scanning && _startup == null ? _startScan : null,
                icon: _scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.bluetooth_searching),
                label: Text(_scanning ? 'Scanning…' : 'Scan'),
              ),
              const SizedBox(height: 12),
              Expanded(child: _scanResultsView(theme)),
            ],
          ),
        ),
      ),
    );
  }

  // 연결 후: AppBar에는 STOP / 설정 두 아이콘만. 본문은 탭 가득.
  // 디바이스 이름·MTU·배터리·last line 같은 메타는 설정 시트로 숨긴다.
  Widget _buildConnectedScaffold(BuildContext context) {
    final theme = Theme.of(context);
    final layout = _controlLayout!;
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              const Icon(
                Icons.bluetooth_connected,
                color: Colors.lightGreenAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _connectedDevice == null
                      ? 'Test hub'
                      : _displayName(_connectedDevice!),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(
                Icons.stop_circle,
                color: Colors.redAccent,
                size: 30,
              ),
              tooltip: 'STOP all motors',
              onPressed: _emergencyStop,
            ),
            IconButton(
              icon: const Icon(Icons.tune),
              tooltip: 'Status / connection',
              onPressed: () => _openSettingsPage(context),
            ),
          ],
          bottom: !_ready || _disconnecting
              ? null
              : TabBar(
                  onTap: (_) => _emergencyStop(),
                  tabs: [
                    _playTab(Icons.directions_car, '운전', layout.landscape),
                    _playTab(Icons.piano, '피아노', layout.landscape),
                    _playTab(Icons.text_fields, '글자', layout.landscape),
                    _playTab(Icons.lightbulb, '조명', layout.landscape),
                  ],
                ),
        ),
        body: SafeArea(
          child: !_ready || _disconnecting
              ? _startupPanel()
              : TabBarView(
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    KeyedSubtree(
                      key: ValueKey(layout),
                      child: _driveTab(
                        theme,
                        landscape: layout.landscape,
                        wide: layout.wide,
                      ),
                    ),
                    _pianoTab(landscape: layout.landscape),
                    _textTab(wide: layout.wide),
                    _fxTab(wide: layout.wide),
                  ],
                ),
        ),
      ),
    );
  }

  String get _startupMessage {
    if (_disconnecting) return '연결 해제 중…';
    final session = _startup;
    return switch (session?.state) {
      HubStartupState.preparing || HubStartupState.starting => '허브 프로그램 시작 중…',
      HubStartupState.ready => '허브 준비 완료',
      HubStartupState.checking => 'Hub OK 응답 대기 중…',
      HubStartupState.startFailed when session?.programRunning == true =>
        '이미 실행 중인 프로그램이 있어요. Hub OK로 확인하세요.',
      HubStartupState.startFailed => 'slot 0 시작 실패. Hub OK로 확인하거나 다시 연결하세요.',
      HubStartupState.startTimedOut => '허브 준비 응답 없음. Hub OK로 확인하거나 다시 연결하세요.',
      HubStartupState.checkFailed =>
        'Hub OK 확인 실패. slot 0에 main.py를 저장하고 다시 연결하세요.',
      HubStartupState.stopped => '허브 프로그램이 멈췄어요. 다시 연결하세요.',
      null => widget.testSend != null ? '허브 준비 완료' : '연결 끊김',
    };
  }

  Widget _startupPanel() {
    final session = _startup;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_startupMessage, textAlign: TextAlign.center),
            if (session?.state == HubStartupState.starting)
              const Text(
                'slot 0에 저장된 main.py가 필요해요.',
                textAlign: TextAlign.center,
              ),
            if (session?.canCheck ?? false)
              _quickButton('Hub OK', _manualHubOk),
            if (!_disconnecting) _quickButton('연결 끊고 다시 선택', _disconnect),
            if (_lastWrite.isNotEmpty)
              Text(_lastWrite, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }

  Widget _playTab(IconData icon, String label, bool landscape) {
    if (!landscape) return Tab(icon: Icon(icon), text: label);
    return Tab(
      height: 48,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }

  void _openSettingsPage(BuildContext rootCtx) {
    _emergencyStop();
    Navigator.of(rootCtx)
        .push(
          MaterialPageRoute<void>(
            builder: (sheetCtx) {
              // sheet은 독립 위젯 트리라 부모 setState가 닿지 않는다.
              // Battery refresh 직후 한 번 setSheetState로 새 값을 끌어온다.
              return StatefulBuilder(
                builder: (ctx, setSheetState) {
                  _refreshSettings = () {
                    if (ctx.mounted) setSheetState(() {});
                  };
                  final theme = Theme.of(ctx);
                  final age = _batteryAt == null
                      ? ''
                      : '   (${DateTime.now().difference(_batteryAt!).inSeconds}s 전)';
                  final batLine = _batteryMv == null
                      ? '🔋 Battery: 🔄 Refresh를 누르면 허브가 알려줍니다'
                      : '🔋 ${(_batteryMv! / 1000).toStringAsFixed(2)} V'
                            '${_batteryMa == null ? '' : '   ⚡ $_batteryMa mA'}$age';
                  return Scaffold(
                    appBar: AppBar(title: const Text('리모컨 설정')),
                    body: ListView(
                      padding: const EdgeInsets.all(20),
                      children: [
                        Text(
                          '연결: ${_connectedDevice == null ? (widget.testSend == null ? '연결 끊김' : 'Test hub') : _displayName(_connectedDevice!)}  (MTU=${_mtu ?? (widget.testSend == null ? '미확인' : widget.testMtu)})',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _startupMessage,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(batLine, style: theme.textTheme.titleSmall),
                        if (_lastHubLine.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            '↩ $_lastHubLine',
                            style: theme.textTheme.bodySmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (_lastWrite.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(_lastWrite, style: theme.textTheme.bodySmall),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            _quickButton(
                              'Hub OK',
                              !_disconnecting &&
                                      (_ready || (_startup?.canCheck ?? false))
                                  ? _manualHubOk
                                  : null,
                            ),
                            _quickButton(
                              '🔄 Battery',
                              _ready && !_disconnecting
                                  ? () => _writeLine('bat')
                                  : null,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: Icon(
                            themeNotifier.value == ThemeMode.dark
                                ? Icons.dark_mode
                                : Icons.light_mode,
                          ),
                          title: const Text('다크 모드'),
                          subtitle: const Text('오래된 화면용 — 흰 바탕 줄이기'),
                          value: themeNotifier.value == ThemeMode.dark,
                          onChanged: (_) {
                            _toggleTheme();
                            setSheetState(() {});
                          },
                        ),
                        const SizedBox(height: 4),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.link_off),
                          label: const Text('Disconnect'),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _disconnect();
                          },
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '⚠ Pybricks Code에서 main.py를 slot 0에 Run하고 허브를 정상 종료해 저장하세요.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const Divider(height: 32),
                        Text('앱 정보', style: theme.textTheme.titleMedium),
                        Text('버전: $appVersion'),
                        Text('빌드 시각: $buildTime'),
                        const SizedBox(height: 16),
                        Text('변경 이력', style: theme.textTheme.titleMedium),
                        for (final entry in changelog) ...[
                          const SizedBox(height: 8),
                          Text(
                            '${entry.date} · ${entry.version}',
                            style: theme.textTheme.titleSmall,
                          ),
                          Text(entry.changes),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
        )
        .then((_) => _refreshSettings = null);
  }

  Widget _scanResultsView(ThemeData theme) {
    if (_results.isEmpty) {
      return Center(
        child: Text('Hub 미검색. Scan 누르기', style: theme.textTheme.bodyMedium),
      );
    }
    return ListView.separated(
      itemCount: _results.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final r = _results[i];
        return ListTile(
          leading: const Icon(Icons.bluetooth),
          title: Text(_displayName(r.device)),
          subtitle: Text('${r.device.remoteId}  RSSI ${r.rssi}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _startup == null ? () => _connect(r.device) : null,
        );
      },
    );
  }

  Widget _driveTab(
    ThemeData theme, {
    required bool landscape,
    required bool wide,
  }) {
    const hint = '누름 = 진행, 뗌 = 정지';
    if (!landscape) {
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(hint, style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              _auxRow(theme),
              const SizedBox(height: 8),
              _drivePad(),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _auxRow(theme, cellSize: wide ? 120 : 88, gap: 12),
            ),
          ),
          Expanded(
            child: FittedBox(
              alignment: Alignment.centerRight,
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (wide) ...[
                    Text(hint, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                  ],
                  _drivePad(cellSize: wide ? 120 : 88),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pianoTab({required bool landscape}) {
    const names = ['도', '레', '미', '파', '솔', '라', '시'];
    const whites = [
      'C4',
      'D4',
      'E4',
      'F4',
      'G4',
      'A4',
      'B4',
      'C5',
      'D5',
      'E5',
      'F5',
      'G5',
      'A5',
      'B5',
      'C6',
    ];
    const blacks = {
      1: 'C#4',
      2: 'D#4',
      4: 'F#4',
      5: 'G#4',
      6: 'A#4',
      8: 'C#5',
      9: 'D#5',
      11: 'F#5',
      12: 'G#5',
      13: 'A#5',
    };
    // The installed hub supports snd note through C5 and snd beep for Hz.
    const upperHz = {
      'C#5': 554,
      'D5': 587,
      'D#5': 622,
      'E5': 659,
      'F5': 698,
      'F#5': 740,
      'G5': 784,
      'G#5': 831,
      'A5': 880,
      'A#5': 932,
      'B5': 988,
      'C6': 1047,
    };
    void play(String note) {
      final hz = upperHz[note];
      final line = hz == null ? 'snd note $note 200' : 'snd beep $hz 200';
      if (_lineBytes(line).length <=
          (_mtu ?? (widget.testSend == null ? 23 : widget.testMtu)) - 3) {
        _writeLine(line);
      }
    }

    return Padding(
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(
        builder: (context, size) {
          // Use available width after SafeArea/padding, not the display width.
          final twoOctaves = landscape && size.maxWidth >= 900;
          final whiteCount = twoOctaves ? whites.length : 8;
          final keyWidth = size.maxWidth / whiteCount;
          final blackWidth = keyWidth * 0.6;
          return Stack(
            children: [
              Row(
                children: List.generate(
                  whiteCount,
                  (i) => Expanded(
                    child: _PianoKey(
                      key: ValueKey('note-${whites[i]}'),
                      label: names[i % names.length],
                      sharp: false,
                      onPress: () => play(whites[i]),
                    ),
                  ),
                ),
              ),
              for (final entry in blacks.entries)
                if (entry.key < whiteCount)
                  Positioned(
                    left: keyWidth * entry.key - blackWidth / 2,
                    top: 0,
                    width: blackWidth,
                    height: size.maxHeight * 0.60,
                    child: _PianoKey(
                      key: ValueKey('note-${entry.value}'),
                      label: '',
                      sharp: true,
                      onPress: () => play(entry.value),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  void _sendText() {
    final raw = _textController.text;
    final text = raw.replaceAll(RegExp(r' +'), ' ').trim();
    final mtu = widget.testSend == null ? (_mtu ?? 23) : widget.testMtu;
    String? error;
    if (!raw.codeUnits.every((unit) => unit >= 0x20 && unit <= 0x7e)) {
      error = '지원하지 않는 글자가 있어요';
    } else if (text.isEmpty) {
      error = '글자를 입력해 주세요';
    } else if (text.length > 16 ||
        utf8.encode('dsp text $text\n').length + 1 > mtu - 3) {
      error = '글자가 너무 길어요';
    }
    setState(() => _textError = error);
    if (error == null) _writeLine('dsp text $text');
  }

  Widget _textTab({required bool wide}) {
    final field = TextField(
      controller: _textController,
      maxLines: 1,
      decoration: InputDecoration(
        labelText: '영어, 숫자와 기호',
        errorText: _textError,
        isDense: wide,
      ),
      onChanged: (_) {
        if (_textError != null) setState(() => _textError = null);
      },
      onSubmitted: (_) => _sendText(),
    );
    final actions = Row(
      children: [
        Expanded(
          child: FilledButton(onPressed: _sendText, child: const Text('보여주기')),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            onPressed: () => _writeLine('dsp clear'),
            child: const Text('지우기'),
          ),
        ),
      ],
    );
    if (wide) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: 16),
                Expanded(child: actions),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [field, const SizedBox(height: 12), actions],
      ),
    );
  }

  Widget _fxTab({required bool wide}) {
    Widget light(String label, String line) => FilledButton.tonal(
      style: wide
          ? FilledButton.styleFrom(minimumSize: const Size(112, 64))
          : null,
      onPressed: () => _writeLine(line),
      child: Text(label),
    );
    return Center(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          light('Red', 'lit 255 0 0'),
          light('Green', 'lit 0 255 0'),
          light('Blue', 'lit 0 0 255'),
          light('Off', 'lit 0 0 0'),
        ],
      ),
    );
  }

  Widget _quickButton(
    String label,
    VoidCallback? onTap, {
    bool emphasis = false,
  }) {
    if (emphasis) {
      return FilledButton.icon(
        onPressed: onTap,
        icon: const Icon(Icons.stop_circle),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: Colors.red.shade600,
          foregroundColor: Colors.white,
        ),
      );
    }
    return FilledButton.tonal(onPressed: onTap, child: Text(label));
  }

  // A 포트 보조 모터 — 주행 좌우와 따로 노는 자기만의 좌우. 방향표와 헷갈리지
  // 않게 색(tertiary)과 아이콘(겹화살표)을 다르게 둔다. 데드맨은 `aux stp`.
  Widget _auxRow(ThemeData theme, {double cellSize = 88, double gap = 88}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('가운데 모터', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PadCell(
              size: cellSize,
              child: _DirButton(
                Icons.keyboard_double_arrow_left,
                'aux lft',
                this,
                stopLine: 'aux stp',
                tertiary: true,
              ),
            ),
            SizedBox(width: gap),
            _PadCell(
              size: cellSize,
              child: _DirButton(
                Icons.keyboard_double_arrow_right,
                'aux rgt',
                this,
                stopLine: 'aux stp',
                tertiary: true,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _drivePad({double cellSize = 88}) {
    Widget cell([Widget? child]) => _PadCell(size: cellSize, child: child);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            cell(),
            cell(_DirButton(Icons.arrow_upward, 'drv rev', this)),
            cell(),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 차체의 앞을 반대로 써도 제자리 회전 방향은 뒤집지 않는다.
            cell(_DirButton(Icons.arrow_back, 'drv lft', this)),
            cell(_CenterStop(this)),
            cell(_DirButton(Icons.arrow_forward, 'drv rgt', this)),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            cell(),
            cell(_DirButton(Icons.arrow_downward, 'drv fwd', this)),
            cell(),
          ],
        ),
      ],
    );
  }
}

class _PianoKey extends StatefulWidget {
  const _PianoKey({
    super.key,
    required this.label,
    required this.sharp,
    required this.onPress,
  });
  final String label;
  final bool sharp;
  final VoidCallback onPress;

  @override
  State<_PianoKey> createState() => _PianoKeyState();
}

class _PianoKeyState extends State<_PianoKey> {
  bool pressed = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.key.toString(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          setState(() => pressed = true);
          widget.onPress();
        },
        onTapUp: (_) => setState(() => pressed = false),
        onTapCancel: () => setState(() => pressed = false),
        child: Container(
          decoration: BoxDecoration(
            color: pressed
                ? Colors.orange
                : (widget.sharp ? Colors.black : Colors.white),
            border: Border.all(color: Colors.black54),
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(5),
            ),
          ),
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            widget.label,
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}

class _PadCell extends StatelessWidget {
  final Widget? child;
  final double size;
  const _PadCell({required this.size, this.child});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(dimension: size, child: child);
  }
}

class _DirButton extends StatefulWidget {
  final IconData icon;
  final String pressLine;
  final _HomeScreenState owner;
  final String stopLine;
  final bool tertiary;
  const _DirButton(
    this.icon,
    this.pressLine,
    this.owner, {
    this.stopLine = 'drv stp',
    this.tertiary = false,
  });

  @override
  State<_DirButton> createState() => _DirButtonState();
}

class _DirButtonState extends State<_DirButton> {
  bool _pressed = false;

  void _release() {
    if (_pressed) setState(() => _pressed = false);
    widget.owner._writeLine(widget.stopLine);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = widget.tertiary
        ? (_pressed ? scheme.tertiary : scheme.tertiaryContainer)
        : (_pressed ? scheme.secondary : scheme.secondaryContainer);
    final foreground = widget.tertiary
        ? (_pressed ? scheme.onTertiary : scheme.onTertiaryContainer)
        : (_pressed ? scheme.onSecondary : scheme.onSecondaryContainer);
    return GestureDetector(
      onTapDown: (_) {
        setState(() => _pressed = true);
        widget.owner._writeLine(widget.pressLine);
      },
      onTapUp: (_) => _release(),
      onTapCancel: _release,
      child: Container(
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(widget.icon, size: 40, color: foreground),
      ),
    );
  }
}

class _CenterStop extends StatelessWidget {
  final _HomeScreenState owner;
  const _CenterStop(this.owner);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => owner._writeLine('drv stp'),
      child: Container(
        margin: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.red.shade600,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.stop, size: 40, color: Colors.white),
      ),
    );
  }
}
