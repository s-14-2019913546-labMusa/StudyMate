import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studymate/app_hide_service.dart';
import 'package:studymate/app_lock_service.dart';
import 'package:studymate/calculator_disguise.dart';
import 'package:studymate/main.dart';

void main() {
  final calls = <String>[];

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('studymate/hide'), (c) async {
      if (c.method == 'isOn') return false;
      calls.add('${c.arguments['on']}');
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    AppHide.on.value = false;
    calls.clear();
    await AppLockService().init();
  });

  test('calculator', () {
    expect(calcFormat(calcEval('12+3×4')!), '24');
    expect(calcFormat(calcEval('10÷4−1')!), '1.5');
    expect(calcFormat(calcEval('−5+2')!), '-3');
    expect(calcFormat(calcEval('200×10%')!), '20');
    expect(calcFormat(calcEval('0.1+0.2')!), '0.3');
    expect(calcFormat(calcEval('9−2−3')!), '4');
    for (final bad in ['', '5+', '1÷0', '1..2', '×3']) {
      expect(calcEval(bad), isNull, reason: bad);
    }
  });

  test('needs App Lock; turning the lock off shows the app again', () async {
    expect(await AppHide.set(true), isFalse);
    await AppLockService().enableAppLock('1234', biometric: false, deviceCredential: false);
    expect(await AppHide.set(true), isTrue);
    expect(AppHide.on.value, isTrue);
    await AppLockService().disableAppLock();
    expect(AppHide.on.value, isFalse);
    expect(calls, ['true', 'false']);
  });

  testWidgets('hidden app shows a calculator until PIN and =', (tester) async {
    await AppLockService().enableAppLock('1234', biometric: false, deviceCredential: false);
    await AppHide.set(true);
    AppLockService().lockSession();
    await tester.pumpWidget(const MaterialApp(home: LockGate(child: Scaffold(body: Text('secret')))));
    await tester.pumpAndSettle();
    expect(find.byType(CalculatorDisguise), findsOneWidget);

    Future<void> type(String keys) async {
      for (final k in keys.split('')) {
        await tester.tap(find.widgetWithText(FilledButton, k));
        await tester.pump();
      }
    }

    await type('4321=');
    expect(AppLockService().isLocked, isTrue);
    await type('C1234=');
    await tester.pumpAndSettle();
    expect(AppLockService().isLocked, isFalse);
    expect(find.byType(CalculatorDisguise), findsNothing);
    await AppLockService().disableAppLock();
  });
}
