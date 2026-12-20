import 'dart:async';
import 'dart:convert';

enum HubStartupState {
  preparing,
  starting,
  ready,
  startFailed,
  startTimedOut,
  checking,
  checkFailed,
  stopped,
}

/// One subscription and at most one automatic START per BLE connection.
/// An ATT write ACK or a firmware running flag does not identify main.py.
class HubStartup {
  HubStartup({required this.onChanged, required this.onLine});

  final void Function() onChanged;
  final void Function(String) onLine;
  HubStartupState state = HubStartupState.preparing;
  bool? programRunning;
  bool _closed = false;
  bool _dispatched = false;
  bool _acked = false;
  bool _confirmed = false;
  Timer? _deadline;
  String _stdout = '';

  bool get ready => !_closed && state == HubStartupState.ready;
  bool get canCheck =>
      !_closed &&
      switch (state) {
        HubStartupState.startFailed || HubStartupState.startTimedOut => true,
        _ => false,
      };

  Future<void> start(
    Future<void> Function(List<int>, bool Function()) write,
  ) async {
    if (_closed || state != HubStartupState.preparing) return;
    await _exchange(
      HubStartupState.starting,
      HubStartupState.startFailed,
      HubStartupState.startTimedOut,
      const Duration(seconds: 5),
      (dispatch) => write(const [0x01, 0x00], dispatch),
    ); // START_USER_PROGRAM, slot 0
  }

  Future<void> check(Future<void> Function(bool Function()) write) async {
    if (!canCheck) return;
    await _exchange(
      HubStartupState.checking,
      HubStartupState.checkFailed,
      HubStartupState.checkFailed,
      const Duration(seconds: 5),
      write,
    );
  }

  Future<void> _exchange(
    HubStartupState pending,
    HubStartupState failed,
    HubStartupState timedOut,
    Duration timeout,
    Future<void> Function(bool Function()) write,
  ) async {
    _dispatched = _acked = _confirmed = false;
    _setState(pending);
    final deadline = _deadline = Timer(timeout, () => _setState(timedOut));
    bool current() =>
        !_closed && state == pending && identical(_deadline, deadline);
    bool dispatch() {
      if (!current() || _dispatched) return false;
      _stdout = ''; // Discard any partial line from before the command.
      _dispatched = true;
      return true;
    }

    try {
      await write(dispatch);
      if (!current() || !_dispatched) return;
      _acked = true;
      _maybeReady();
    } catch (_) {
      if (current()) _setState(failed);
    }
  }

  void onNotify(List<int> bytes) {
    if (_closed || bytes.isEmpty) return;
    // Pybricks STATUS_REPORT: uint32 little-endian flags, running is bit 6.
    if (bytes.first == 0x00 && bytes.length >= 5) {
      final running = bytes[1] & 0x40 != 0;
      final wasRunning = programRunning;
      programRunning = running;
      if (wasRunning == true &&
          !running &&
          (ready ||
              state == HubStartupState.starting ||
              state == HubStartupState.checking)) {
        _setState(HubStartupState.stopped);
      } else if (wasRunning != running) {
        onChanged();
      }
      return;
    }
    if (bytes.first != 0x01) return; // WRITE_STDOUT
    _stdout += utf8.decode(bytes.sublist(1), allowMalformed: true);
    while (true) {
      final nl = _stdout.indexOf('\n');
      if (nl < 0) break;
      final line = _stdout.substring(0, nl).trim();
      _stdout = _stdout.substring(nl + 1);
      if (line.isEmpty) continue;
      if (_dispatched &&
          ((state == HubStartupState.starting && line == 'rdy') ||
              (state == HubStartupState.checking && line == 'ok hub info'))) {
        _confirmed = true;
        _maybeReady();
      }
      onLine(line);
    }
    if (_stdout.length > 1024) _stdout = '';
  }

  void _maybeReady() {
    if (_acked && _confirmed) _setState(HubStartupState.ready);
  }

  void _setState(HubStartupState next) {
    _deadline?.cancel();
    _deadline = null;
    state = next;
    onChanged();
  }

  void close() {
    _closed = true;
    _deadline?.cancel();
    _deadline = null;
    _stdout = '';
  }
}
