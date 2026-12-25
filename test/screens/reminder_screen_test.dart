import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:burpeebata/screens/reminder_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.burpeebata.app/morning_reminder');
  late bool enabled;
  late bool permissionGranted;

  setUp(() {
    enabled = false;
    permissionGranted = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getSettings':
          return {
            'enabled': enabled,
            'hour': 6,
            'minute': 0,
            'canNotify': permissionGranted,
          };
        case 'setEnabled':
          enabled = call.arguments as bool;
          return null;
        case 'requestPermission':
          return permissionGranted;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> openAndTapSwitch(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: ReminderScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Wake-up time'), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
  }

  testWidgets('turning the reminder on shows the wake-up time', (tester) async {
    await openAndTapSwitch(tester);

    expect(enabled, isTrue);
    expect(find.text('Wake-up time'), findsOneWidget);
    expect(find.text('6:00 AM'), findsOneWidget);
  });

  testWidgets('stays off and explains when permission is denied',
      (tester) async {
    permissionGranted = false;
    await openAndTapSwitch(tester);

    expect(enabled, isFalse);
    expect(find.textContaining('Notifications are blocked'), findsOneWidget);
  });
}
