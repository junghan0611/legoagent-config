import 'package:flutter_test/flutter_test.dart';
import 'package:legoagent/build_info.dart';
import 'package:legoagent/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('idle screen starts light and the theme toggle still works', (
    tester,
  ) async {
    addTearDown(() => themeNotifier.value = ThemeMode.light);
    await tester.pumpWidget(const LegoAgentApp());
    final scan = find.text('Scan');
    expect(scan, findsOneWidget);
    expect(Theme.of(tester.element(scan)).brightness, Brightness.light);
    await tester.tap(find.byTooltip('테마 전환 (다크/라이트)'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(scan)).brightness, Brightness.dark);
  });

  testWidgets(
    'small portrait drive is visible without scrolling and stops on release and tab',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            testSend: (line) async {
              sent.add(line);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SingleChildScrollView), findsNothing);
      for (final icon in [
        Icons.arrow_upward,
        Icons.arrow_downward,
        Icons.arrow_back,
        Icons.arrow_forward,
        Icons.keyboard_double_arrow_left,
        Icons.keyboard_double_arrow_right,
      ]) {
        final rect = tester.getRect(find.byIcon(icon));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThanOrEqualTo(568));
        final detector = find
            .ancestor(
              of: find.byIcon(icon),
              matching: find.byType(GestureDetector),
            )
            .first;
        final hitRect = tester.getRect(detector);
        expect(hitRect.width, greaterThanOrEqualTo(48));
        expect(hitRect.height, greaterThanOrEqualTo(48));
      }
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.arrow_upward)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await gesture.up();
      await tester.pump();
      expect(sent, containsAllInOrder(['drv rev', 'drv stp']));
      sent.clear();
      await tester.tap(find.text('피아노'));
      await tester.pumpAndSettle();
      expect(sent, containsAllInOrder(['drv stp', 'aux stp']));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('held motor buttons change color until release or cancel', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(testSend: (line) async => sent.add(line))),
    );
    final drive = find.byIcon(Icons.arrow_upward);
    final aux = find.byIcon(Icons.keyboard_double_arrow_left);
    Color? background(Finder icon) {
      final box = find
          .ancestor(of: icon, matching: find.byType(Container))
          .first;
      return (tester.widget<Container>(box).decoration as BoxDecoration).color;
    }

    final scheme = Theme.of(tester.element(drive)).colorScheme;
    final drivePress = await tester.startGesture(tester.getCenter(drive));
    await tester.pump(const Duration(milliseconds: 150));
    expect(background(drive), scheme.secondary);
    expect(background(aux), scheme.tertiaryContainer);
    await tester.pump(const Duration(milliseconds: 500));
    expect(background(drive), scheme.secondary);
    expect(sent, ['drv rev']);
    await drivePress.up();
    await tester.pump();
    expect(background(drive), scheme.secondaryContainer);
    expect(sent, ['drv rev', 'drv stp']);

    sent.clear();
    final auxPress = await tester.startGesture(tester.getCenter(aux));
    await tester.pump(const Duration(milliseconds: 150));
    expect(background(aux), scheme.tertiary);
    expect(background(drive), scheme.secondaryContainer);
    await auxPress.cancel();
    await tester.pump();
    expect(background(aux), scheme.tertiaryContainer);
    expect(sent, ['aux lft', 'aux stp']);
  });

  testWidgets('piano and text send bounded single-line commands', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          testSend: (line) async {
            sent.add(line);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('피아노'));
    await tester.pumpAndSettle();
    sent.clear();
    for (final note in ['C4', 'D4', 'E4', 'F4', 'G4', 'A4', 'B4', 'C5']) {
      await tester.tap(find.byKey(ValueKey('note-$note')));
      await tester.pump();
    }
    expect(sent, [
      'snd note C4 200',
      'snd note D4 200',
      'snd note E4 200',
      'snd note F4 200',
      'snd note G4 200',
      'snd note A4 200',
      'snd note B4 200',
      'snd note C5 200',
    ]);
    await tester.tap(find.text('글자'));
    await tester.pumpAndSettle();
    sent.clear();
    await tester.enterText(find.byType(TextField), 'HELLO');
    await tester.tap(find.text('보여주기'));
    await tester.pump();
    expect(sent, ['dsp text HELLO']);
    tester.widget<TextField>(find.byType(TextField)).controller!.text =
        'HI\ndrv fwd';
    await tester.tap(find.text('보여주기'));
    await tester.pump();
    expect(find.text('지원하지 않는 글자가 있어요'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'ABCDEFGHIJ');
    await tester.tap(find.text('보여주기'));
    await tester.pump();
    expect(find.text('글자가 너무 길어요'), findsOneWidget);
    await tester.tap(find.text('지우기'));
    await tester.pump();
    expect(sent, ['dsp text HELLO', 'dsp clear']);
    await tester.enterText(find.byType(TextField), '  A  ~! ');
    await tester.tap(find.text('보여주기'));
    await tester.pump();
    expect(sent.last, 'dsp text A ~!');
    await tester.enterText(find.byType(TextField), '한글');
    await tester.tap(find.text('보여주기'));
    await tester.pump();
    expect(find.text('지원하지 않는 글자가 있어요'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456789');
    await tester.tap(find.text('보여주기'));
    await tester.pump();
    expect(sent.last, 'dsp text 123456789');
  });

  testWidgets(
    'all play tabs fit small portrait; text buttons remain above keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(testSend: (_) async {})),
      );
      await tester.pumpAndSettle();
      for (final tab in ['운전', '피아노', '글자', '조명']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        expect(find.byType(SingleChildScrollView), findsNothing, reason: tab);
        expect(tester.takeException(), isNull, reason: tab);
        if (tab == '피아노') {
          for (final note in ['C4', 'D4', 'E4', 'F4', 'G4', 'A4', 'B4', 'C5']) {
            final rect = tester.getRect(find.byKey(ValueKey('note-$note')));
            expect(rect.width, greaterThan(30));
            expect(rect.height, greaterThanOrEqualTo(48));
            expect(rect.bottom, lessThanOrEqualTo(568));
          }
        }
      }
      await tester.tap(find.text('글자'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      for (final label in ['보여주기', '지우기']) {
        final rect = tester.getRect(find.text(label));
        expect(rect.bottom, lessThanOrEqualTo(318));
        await tester.tap(find.text(label));
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings shows build history and manual battery, safe to leave during refresh',
    (tester) async {
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            testSend: (line) async {
              sent.add(line);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Status / connection'));
      await tester.pumpAndSettle();
      expect(sent, containsAllInOrder(['drv stp', 'aux stp']));
      expect(sent, isNot(contains('bat')));
      expect(sent, isNot(contains('hub info')));
      expect(find.text('리모컨 설정'), findsOneWidget);
      expect(find.textContaining('연결: Test hub'), findsOneWidget);
      await tester.tap(find.text('Hub OK'));
      await tester.pump();
      expect(sent, contains('hub info'));
      await tester.tap(find.text('🔄 Battery'));
      await tester.pump();
      expect(sent, contains('bat'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Status / connection'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('변경 이력'), 250);
      expect(find.text('버전: $appVersion'), findsOneWidget);
      expect(find.text('빌드 시각: $buildTime'), findsOneWidget);
      for (final entry in [
        '2026-12-20 · 1.1.5+7',
        '2026-12-20 · 1.1.4+6',
        '2026-12-20 · 1.1.3+5',
        '2026-12-20 · 1.1.2+4',
        '2026-11-08 · 1.1.1+3',
        '2026-11-08 · 1.1.0+2',
        '2026-11-03 · 기존 리모컨',
      ]) {
        final label = find.text(entry);
        await tester.scrollUntilVisible(label, 100);
        expect(label.hitTestable(), findsOneWidget);
      }
      expect(find.text('2026-11-03 · 기존 리모컨'), findsOneWidget);
      const suppliedVersion = String.fromEnvironment('APP_VERSION');
      const suppliedBuildTime = String.fromEnvironment('BUILD_TIME');
      expect(appVersion, suppliedVersion.isEmpty ? '개발 빌드' : suppliedVersion);
      expect(
        buildTime,
        suppliedBuildTime.isEmpty ? '빌드 시각 미기록' : suppliedBuildTime,
      );
    },
  );

  testWidgets(
    'piano keys have independent hit targets in portrait and landscape',
    (tester) async {
      final sent = <String>[];
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            testSend: (line) async {
              sent.add(line);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('피아노'));
      await tester.pumpAndSettle();
      sent.clear();
      for (final note in ['C#4', 'D#4', 'F#4', 'G#4', 'A#4']) {
        final finder = find.byKey(ValueKey('note-$note'));
        final rect = tester.getRect(finder);
        expect(rect.width, closeTo(22.8, 0.2));
        final gesture = await tester.startGesture(rect.center);
        await tester.pump(const Duration(milliseconds: 150));
        expect(sent.last, 'snd note $note 200');
        expect(
          find.descendant(
            of: finder,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).color == Colors.orange,
            ),
          ),
          findsOneWidget,
        );
        await gesture.up();
        await tester.pump();
      }
      expect(sent.length, 5);
      final white = tester.getRect(find.byKey(const ValueKey('note-C4')));
      await tester.tapAt(Offset(white.right - 2, white.bottom - 10));
      await tester.pump();
      expect(sent.length, 6);
      expect(sent.last, 'snd note C4 200');
      tester.view.physicalSize = const Size(568, 320);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('note-C#4'))).width,
        greaterThan(40),
      );
      for (final tab in ['운전', '글자', '피아노']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
        expect(find.byType(SingleChildScrollView), findsNothing);
        if (tab == '운전') {
          final detector = find
              .ancestor(
                of: find.byIcon(Icons.arrow_upward),
                matching: find.byType(GestureDetector),
              )
              .first;
          final rect = tester.getRect(detector);
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));
        }
      }
    },
  );

  for (final dpr in [1.5, 1.75, 2.0, 3.0]) {
    testWidgets('K8 landscape is a full remote at DPR $dpr', (tester) async {
      tester.view.physicalSize = const Size(1920, 1200);
      tester.view.devicePixelRatio = dpr;
      tester.view.viewPadding = const FakeViewPadding(right: 28);
      tester.view.padding = const FakeViewPadding(right: 28);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(testSend: (line) async => sent.add(line))),
      );
      await tester.pumpAndSettle();
      final width = 1920 / dpr;
      final height = 1200 / dpr;
      for (final icon in [
        Icons.arrow_upward,
        Icons.arrow_downward,
        Icons.arrow_back,
        Icons.arrow_forward,
        Icons.stop,
        Icons.keyboard_double_arrow_left,
        Icons.keyboard_double_arrow_right,
      ]) {
        final finder = find.byIcon(icon);
        final detector = find
            .ancestor(of: finder, matching: find.byType(GestureDetector))
            .first;
        expect(finder.hitTestable(), findsOneWidget);
        final rect = tester.getRect(detector);
        expect(rect.shortestSide, greaterThanOrEqualTo(80));
        expect(rect.bottom, lessThanOrEqualTo(height));
        if (icon == Icons.keyboard_double_arrow_left ||
            icon == Icons.keyboard_double_arrow_right) {
          expect(rect.right, lessThan(width / 2));
        } else {
          expect(rect.left, greaterThan(width / 2));
        }
      }
      final rightIcon = find.byIcon(Icons.arrow_forward);
      final rightDetector = find
          .ancestor(of: rightIcon, matching: find.byType(GestureDetector))
          .first;
      expect(
        tester.getRect(rightDetector).right,
        closeTo(width - 28 / dpr - 12, 1),
      );
      final driveLines = {
        Icons.arrow_upward: 'drv rev',
        Icons.arrow_downward: 'drv fwd',
        Icons.arrow_back: 'drv lft',
        Icons.arrow_forward: 'drv rgt',
      };
      for (final entry in driveLines.entries) {
        final drive = await tester.startGesture(
          tester.getCenter(find.byIcon(entry.key)),
        );
        await tester.pump(const Duration(milliseconds: 150));
        await drive.up();
        await tester.pump();
        expect(sent, [entry.value, 'drv stp']);
        sent.clear();
      }
      final center = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.arrow_upward)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await center.cancel();
      await tester.pump();
      expect(sent, ['drv rev', 'drv stp']);
      sent.clear();
      final aux = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.keyboard_double_arrow_left)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await aux.cancel();
      await tester.pump();
      expect(sent, ['aux lft', 'aux stp']);

      for (final tab in ['피아노', '글자', '조명']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        expect(find.byType(SingleChildScrollView), findsNothing, reason: tab);
        expect(tester.takeException(), isNull, reason: tab);
        if (tab == '피아노') {
          final sharp = find.byKey(const ValueKey('note-C#4'));
          expect(tester.getSize(sharp).width, greaterThanOrEqualTo(36));
          sent.clear();
          await tester.tap(sharp);
          await tester.pump();
          expect(sent, ['snd note C#4 200']);
        }
        if (tab == '글자') {
          await tester.enterText(find.byType(TextField), '한글');
          tester.view.viewInsets = const FakeViewPadding(bottom: 680);
          await tester.pumpAndSettle();
          sent.clear();
          await tester.tap(find.text('보여주기').hitTestable());
          await tester.pumpAndSettle();
          expect(find.text('지원하지 않는 글자가 있어요'), findsOneWidget);
          await tester.tap(find.text('지우기').hitTestable());
          await tester.pump();
          expect(sent, ['dsp clear']);
          expect(tester.takeException(), isNull);
          tester.view.resetViewInsets();
        }
        if (tab == '조명') {
          sent.clear();
          await tester.tap(find.text('Blue').hitTestable());
          await tester.pump();
          expect(sent, ['lit 0 0 255']);
        }
      }
    });
  }

  testWidgets(
    'K8 two-octave whites and sharps have independent hits at MTU 23',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1200);
      tester.view.devicePixelRatio = 1.75;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(testSend: (line) async => sent.add(line))),
      );
      await tester.tap(find.text('피아노'));
      await tester.pumpAndSettle();
      sent.clear();
      final cases = {
        'C4': 'snd note C4 200',
        'B4': 'snd note B4 200',
        'C5': 'snd note C5 200',
        'C#5': 'snd beep 554 200',
        'D#5': 'snd beep 622 200',
        'F#5': 'snd beep 740 200',
        'G#5': 'snd beep 831 200',
        'A#5': 'snd beep 932 200',
        'B5': 'snd beep 988 200',
        'C6': 'snd beep 1047 200',
      };
      for (final entry in cases.entries) {
        final finder = find.byKey(ValueKey('note-${entry.key}'));
        final rect = tester.getRect(finder);
        if (entry.key.contains('#')) {
          expect(rect.width, greaterThan(40));
          await tester.tapAt(rect.center);
        } else {
          expect(rect.width, greaterThan(65));
          await tester.tapAt(Offset(rect.center.dx, rect.bottom - 10));
        }
        await tester.pump();
        expect(sent, [entry.value]);
        expect(
          2 + sent.single.length,
          lessThanOrEqualTo(20),
        ); // opcode + newline
        sent.clear();
      }
      // No sharps between E/F or B/C, including the octave boundary.
      for (final note in ['E#4', 'B#4', 'E#5', 'B#5']) {
        expect(find.byKey(ValueKey('note-$note')), findsNothing);
      }
      tester.view.physicalSize = const Size(1000, 620);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-C5')), findsOneWidget);
      expect(find.byKey(const ValueKey('note-C#5')), findsNothing);
      expect(find.byKey(const ValueKey('note-C6')), findsNothing);
    },
  );

  testWidgets(
    'rotating with drive held stops both motors without a new press',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1920);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(testSend: (line) async => sent.add(line))),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.arrow_upward)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(sent, ['drv rev']);
      tester.view.physicalSize = const Size(1920, 1200);
      await tester.pumpAndSettle();
      expect(sent, containsAllInOrder(['drv rev', 'drv stp', 'aux stp']));
      expect(sent.where((line) => !line.endsWith(' stp')), ['drv rev']);
      await gesture.up();
    },
  );

  testWidgets('STOP still sends both motor stops before hub readiness', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          testReady: false,
          testSend: (line) async => sent.add(line),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
    expect(sent, isEmpty);
    await tester.tap(find.byTooltip('STOP all motors'));
    await tester.pumpAndSettle();
    expect(sent, ['drv stp', 'aux stp']);
  });

  testWidgets('each emergency stop is attempted after a write failure', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          testSend: (line) async {
            sent.add(line);
            if (line == 'drv stp') throw Exception('write failed');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('피아노'));
    await tester.pumpAndSettle();
    expect(sent, containsAllInOrder(['drv stp', 'aux stp']));
  });
}
