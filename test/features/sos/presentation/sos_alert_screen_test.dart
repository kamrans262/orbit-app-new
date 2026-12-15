import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/sos/presentation/screens/sos_alert_screen.dart';

void main() {
  Future<void> pumpAtSize(WidgetTester tester, Size size, Widget child) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: child));
    await tester.pump();
  }

  testWidgets('SOS screen is scroll-safe on compact phones', (
    WidgetTester tester,
  ) async {
    await pumpAtSize(tester, const Size(320, 568), SosAlertScreen.demo());

    expect(find.text('SOS Alert'), findsOneWidget);
    expect(
      find.text('Hold for 3 seconds to alert your circle'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Call\nEmergency'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live SOS retains readable bundled-font labels and history', (tester) async {
    var historyOpened = false;
    await pumpAtSize(tester, const Size(430, 932), SosAlertScreen(
      onActivateSos: (_) async => null,
      onViewHistory: () => historyOpened = true,
    ));
    for (final label in [
      '3 second hold', 'Emergency\nContacts', 'Share\nLocation',
      'Record\nAudio', 'Call\nEmergency',
    ]) {
      expect(tester.widget<Text>(find.text(label)).style?.fontFamily, 'Poppins');
    }
    expect(find.text('Preview Responder Map (UI only)'), findsNothing);
    final history = find.text('View SOS Alerts & History');
    await tester.ensureVisible(history);
    await tester.tap(history);
    expect(historyOpened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SOS selected options use red styling only after confirmed selection',
      (tester) async {
    var location = false;
    var recording = false;
    var calls = 0;
    await pumpAtSize(tester, const Size(390, 844), StatefulBuilder(
      builder: (context, setState) => SosAlertScreen(
        shareLocationSelected: location,
        recordingConsentSelected: recording,
        onShareLocation: () => setState(() => location = !location),
        onRecordAudio: () => setState(() => recording = !recording),
        onCallEmergency: () => calls++,
      ),
    ));
    final locationCheck = find.byKey(const ValueKey('sos-action-selected-shareLocation'));
    final recordingCheck = find.byKey(const ValueKey('sos-action-selected-recordAudio'));
    final locationIcon = find.byKey(const ValueKey('sos-action-icon-shareLocation'));
    BoxDecoration decoration(Finder finder) =>
      tester.widget<AnimatedContainer>(finder).decoration! as BoxDecoration;
    expect(locationCheck, findsNothing);
    expect(decoration(locationIcon).gradient, isNull);
    await tester.ensureVisible(locationIcon);
    await tester.tap(locationIcon);
    await tester.pumpAndSettle();
    expect(locationCheck, findsOneWidget);
    expect(decoration(locationIcon).gradient, isNotNull);
    await tester.tap(find.byKey(const ValueKey('sos-action-icon-recordAudio')));
    await tester.pumpAndSettle();
    expect(recordingCheck, findsOneWidget);
    expect(locationCheck, findsOneWidget);
    await tester.tap(locationIcon);
    await tester.pumpAndSettle();
    expect(locationCheck, findsNothing);
    expect(decoration(locationIcon).gradient, isNull);
    await tester.tap(find.byKey(const ValueKey('sos-action-icon-callEmergency')));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.byKey(const ValueKey('sos-action-selected-callEmergency')), findsNothing);
    expect(recordingCheck, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hold progress stays below the outer pulse ring and resets on early release',
      (tester) async {
    var triggered = 0;
    await pumpAtSize(tester, const Size(390, 844),
      SosAlertScreen(onAlertTriggered: (_) => triggered++));
    final circles = find.byKey(const ValueKey<String>('sos-circle-area'));
    final progress = find.byKey(const ValueKey<String>('sos-hold-progress'));
    final bar = find.descendant(of: progress, matching: find.byType(LinearProgressIndicator));
    final button = find.byKey(const ValueKey<String>('sos-trigger-button'));
    expect(tester.getTopLeft(progress).dy - tester.getBottomLeft(circles).dy,
      greaterThan(4.62));
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<LinearProgressIndicator>(bar).value, greaterThan(0));
    expect(tester.getTopLeft(progress).dy - tester.getBottomLeft(circles).dy,
      greaterThan(4.62));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.widget<LinearProgressIndicator>(bar).value, 0);
    expect(triggered, 0);
  });

  testWidgets('holding SOS for 3 seconds triggers exactly once', (
    WidgetTester tester,
  ) async {
    var triggered = 0;
    await pumpAtSize(
      tester,
      const Size(390, 844),
      SosAlertScreen(onAlertTriggered: (_) => triggered += 1),
    );

    final button = find.byKey(const ValueKey<String>('sos-trigger-button'));
    final gesture = await tester.startGesture(tester.getCenter(button));
    // Deliver onTapDown and start the AnimationController in an initial frame
    // before advancing the virtual clock for the three-second hold.
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(seconds: 3, milliseconds: 50));
    expect(triggered, 1);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(triggered, 1);
  });
}
