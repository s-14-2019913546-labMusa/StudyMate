import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:studymate/app_lock_service.dart';
import 'package:studymate/main.dart';
import 'package:studymate/study_chat/chat_bubble_mode.dart';

void main() {
  final lock = AppLockService();
  var time = DateTime(2026, 12, 22, 10);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    time = DateTime(2026, 12, 22, 10);
    lock.now = () => time;
    await lock.init();
    await lock.disableAppLock();
    await lock.setTimeoutSeconds(0);
  });

  Future<void> enable() => lock.enableAppLock('1234', biometric: false, deviceCredential: false);

  test('off: never locks', () {
    lock.onPaused();
    lock.onResumed();
    expect(lock.isLocked, isFalse);
  });

  test('locks at once when leaving the app', () async {
    await enable();
    expect(lock.isLocked, isFalse);
    lock.onPaused();
    expect(lock.isLocked, isTrue);
    lock.unlockSession();
    lock.onResumed(); // phone pattern screen closes after unlocking
    expect(lock.isLocked, isFalse);
  });

  test('one minute option', () async {
    await enable();
    await lock.setTimeoutSeconds(60);
    lock.onPaused();
    time = time.add(const Duration(seconds: 30));
    lock.onResumed();
    expect(lock.isLocked, isFalse);
    lock.onPaused();
    time = time.add(const Duration(seconds: 61));
    lock.onResumed();
    expect(lock.isLocked, isTrue);
  });

  test('five wrong PINs mean a 30 second wait', () async {
    await enable();
    for (var i = 0; i < 5; i++) {
      expect(lock.verifyPin('0000'), isFalse);
    }
    expect(lock.waitSeconds, 30);
    expect(lock.verifyPin('1234'), isFalse);
    time = time.add(const Duration(seconds: 31));
    expect(lock.verifyPin('1234'), isTrue);
  });

  test('a tapped notification waits for the unlock', () async {
    await enable();
    lock.lockSession();
    var opened = 0;
    lock.whenUnlocked(() => opened++);
    expect(opened, 0);
    lock.unlockSession();
    expect(opened, 1);
    lock.lockSession();
    lock.unlockSession();
    expect(opened, 1);
  });

  test('messages know when the lock is on', () async {
    expect(await ChatBubbleMode.appLockOn(), isFalse);
    await enable();
    expect(await ChatBubbleMode.appLockOn(), isTrue);
  });

  testWidgets('lock screen covers every page, even one opened later', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.runAsync(enable);
    lock.lockSession();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      builder: (_, child) => LockGate(child: child!),
      home: const Scaffold(body: Text('home')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('1').hitTestable(), findsOneWidget);
    nav.currentState!.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Center(child: Text('secret chat')))));
    await tester.pumpAndSettle();
    expect(find.text('secret chat').hitTestable(), findsNothing);
    for (final d in ['1', '2', '3', '4']) {
      await tester.tap(find.text(d).hitTestable());
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(lock.isLocked, isFalse);
    expect(find.text('secret chat').hitTestable(), findsOneWidget);
  });
}
