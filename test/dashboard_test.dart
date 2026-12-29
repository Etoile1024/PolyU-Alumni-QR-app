import 'package:alumni_qr/main.dart';
import 'package:alumni_qr/src/card_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(
    () => messenger.setMockMethodCallHandler(CardPlatform.channel, null),
  );

  testWidgets('a paused saved login can be retried without re-entering it', (
    tester,
  ) async {
    var retried = false;
    messenger.setMockMethodCallHandler(CardPlatform.channel, (call) async {
      switch (call.method) {
        case 'state':
          return {
            'paired': true,
            'saved': true,
            'verify': !retried,
            'canRetrySavedLogin': !retried,
            'queued': retried,
          };
        case 'retrySavedLogin':
          expect(call.arguments, isNull);
          retried = true;
          return null;
        default:
          fail('Unexpected call to ${call.method}');
      }
    });
    await tester.pumpWidget(const AlumniApp());
    await tester.pumpAndSettle();
    expect(find.text('Open PolyU Portal'), findsOneWidget);
    await tester.tap(find.text('Retry saved login'));
    await tester.pumpAndSettle();
    expect(retried, isTrue);
    expect(find.text('Retry saved login'), findsNothing);
    expect(find.text('Waiting to refresh your code.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'expired codes stay hidden, and automatic sign-in can be configured',
    (tester) async {
      var saved = false;
      var refreshes = 0;
      messenger.setMockMethodCallHandler(CardPlatform.channel, (call) async {
        if (call.method == 'state') {
          return {
            'paired': true,
            'saved': saved,
            'verify': false,
            'date': '2000-01-01',
            'code': 'expired',
          };
        }
        if (call.method == 'refresh') refreshes++;
        if (call.method == 'login') {
          expect(call.arguments['username'], 'fixture');
          expect(call.arguments['password'], 'test-only');
          saved = true;
        }
        return null;
      });
      await tester.pumpWidget(const AlumniApp());
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(find.byType(QrImageView), findsNothing);
      await tester.tap(find.text('Automatic sign-in'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, ' fixture ');
      await tester.enterText(find.byType(TextFormField).last, 'test-only');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Manage saved login'), findsOneWidget);
      expect(find.text('test-only'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'today’s code is available offline without requesting a new one',
    (tester) async {
      messenger.setMockMethodCallHandler(CardPlatform.channel, (call) async {
        expect(call.method, 'state');
        return {
          'paired': true,
          'date': campusDate(hongKongNow()),
          'code': 'sample',
          'saved': true,
        };
      });
      await tester.pumpWidget(const AlumniApp());
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      final qr = find.byType(QrImageView);
      expect(Theme.of(tester.element(qr)).brightness, Brightness.light);
      expect(tester.widget<QrImageView>(qr).backgroundColor, Colors.white);

      final dispatcher = tester.binding.platformDispatcher;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      final darkTheme = Theme.of(tester.element(qr));
      expect(darkTheme.brightness, Brightness.dark);
      expect(darkTheme.colorScheme.surface.computeLuminance(), lessThan(0.15));
      expect(tester.widget<QrImageView>(qr).backgroundColor, Colors.white);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
