import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:legoagent/hub_startup.dart';

List<int> stdoutEvent(String text) => [0x01, ...utf8.encode(text)];
const running = [0x00, 0x40, 0, 0, 0];

void main() {
  HubStartup session() => HubStartup(onChanged: () {}, onLine: (_) {});

  test(
    'exactly one slot 0 START; only its ACK and current rdy enable controls',
    () async {
      final hub = session();
      addTearDown(hub.close);
      final sent = <List<int>>[];
      final ack = Completer<void>();
      Future<void> write(List<int> bytes, bool Function() dispatch) {
        hub.onNotify(
          stdoutEvent('rdy\n'),
        ); // command was queued, not dispatched
        expect(dispatch(), isTrue);
        sent.add(bytes);
        return ack.future;
      }

      hub.onNotify(stdoutEvent('rdy\n')); // unsolicited, before START
      final started = hub.start(write);
      await hub.start(write);
      hub.onNotify(running);
      hub.onNotify(stdoutEvent('tlm bat v=8000\nnot rdy\n'));
      expect(hub.state, HubStartupState.starting);
      hub.onNotify(stdoutEvent('r'));
      hub.onNotify(stdoutEvent('dy\r\n'));
      expect(hub.ready, isFalse); // stdout may arrive before the ACK
      ack.complete();
      await started;
      expect(hub.ready, isTrue);
      expect(sent, [
        [0x01, 0x00],
      ]); // no telemetry or motor write
      hub.onNotify([0, 0, 0, 0, 0]);
      expect(hub.state, HubStartupState.stopped);
    },
  );

  test(
    'already running/BUSY is not ready without a manual Hub OK response',
    () async {
      final hub = session();
      addTearDown(hub.close);
      hub.onNotify(running);
      await hub.start((_, dispatch) async {
        expect(dispatch(), isTrue);
        throw StateError('BUSY');
      });
      expect(hub.programRunning, isTrue);
      expect(hub.state, HubStartupState.startFailed);
      hub.onNotify(stdoutEvent('rdy\nok hub info\n'));
      expect(hub.ready, isFalse);
      expect(hub.canCheck, isTrue);
      final check = hub.check((dispatch) async {
        expect(dispatch(), isTrue);
      });
      await check;
      expect(hub.state, HubStartupState.checking);
      hub.onNotify(stdoutEvent('rdy\n? hub info\n'));
      expect(hub.ready, isFalse);
      hub.onNotify(stdoutEvent('ok hub info\n'));
      expect(hub.ready, isTrue);
    },
  );

  testWidgets(
    'ACK alone times out; closed session callbacks cannot arm a new connection',
    (tester) async {
      final previous = session();
      await previous.start((_, dispatch) async {
        previous.onNotify(stdoutEvent('rdy\nr'));
        expect(dispatch(), isTrue);
        previous.onNotify(stdoutEvent('dy\n'));
      });
      expect(previous.state, HubStartupState.starting);
      await tester.pump(const Duration(seconds: 6));
      expect(previous.state, HubStartupState.startTimedOut);
      previous.onNotify(stdoutEvent('rdy\n'));
      expect(previous.ready, isFalse);
      previous.close();

      final current = session();
      await current.start((_, dispatch) async {
        expect(dispatch(), isTrue);
      });
      previous.onNotify(stdoutEvent('rdy\n'));
      expect(previous.ready, isFalse);
      expect(current.ready, isFalse);
      current.onNotify(stdoutEvent('rdy\n'));
      expect(current.ready, isTrue);
      current.close();
    },
  );

  testWidgets(
    'late ACK and rdy after the deadline still require manual recovery',
    (tester) async {
      final hub = session();
      final ack = Completer<void>();
      final started = hub.start((_, dispatch) {
        expect(dispatch(), isTrue);
        return ack.future;
      });
      hub.onNotify(stdoutEvent('rdy\n'));
      await tester.pump(const Duration(seconds: 6));
      expect(hub.state, HubStartupState.startTimedOut);
      ack.complete();
      await started;
      expect(hub.ready, isFalse);
      await hub.check((dispatch) async {
        expect(dispatch(), isTrue);
      });
      await tester.pump(const Duration(seconds: 6));
      expect(hub.state, HubStartupState.checkFailed);
      hub.onNotify(stdoutEvent('ok hub info\n'));
      expect(hub.ready, isFalse);
      hub.close();
    },
  );
}
