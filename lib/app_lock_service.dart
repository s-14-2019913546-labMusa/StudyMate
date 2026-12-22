import 'dart:async';

import 'package:chat_bubbles/chat_bubbles.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_hide_service.dart';
import 'language_manager.dart';
import 'study_chat/chat_bubble_mode.dart';

/// অ্যাপ লক। লক থাকলে main.dart পুরো অ্যাপের ওপরে লক স্ক্রিন বসায় (কোনো পেজ তার ওপরে উঠতে পারে না)।
class AppLockService extends ChangeNotifier {
  static final AppLockService _instance = AppLockService._internal();
  factory AppLockService() => _instance;
  AppLockService._internal();

  static const String keyEnabled = 'app_lock_enabled';
  static const String _keyPin = 'app_lock_pin';
  static const String _keyBiometric = 'app_lock_biometric_enabled';
  static const String _keyDeviceCredential = 'app_lock_device_credential';
  static const String _keyTimeout = 'app_lock_timeout_seconds';

  /// পরপর এতবার ভুল পিন দিলে কিছুক্ষণ অপেক্ষা
  static const int maxFails = 5;
  static const int waitAfterFails = 30;

  final LocalAuthentication _auth = LocalAuthentication();
  SharedPreferences? _prefs;
  bool _unlocked = false;
  DateTime? _backgroundTime;
  int _fails = 0;
  DateTime? _blockedUntil;
  VoidCallback? _afterUnlock;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  // ---------- অবস্থা ----------
  bool isAppLockEnabled() => _prefs?.getBool(keyEnabled) ?? false;
  bool isBiometricEnabled() => _prefs?.getBool(_keyBiometric) ?? false;

  /// ফিঙ্গার/ফেস ছাড়াও ফোনের নিজের প্যাটার্ন/পিন দিয়ে খোলা যাবে কি না
  bool allowsDeviceCredential() => _prefs?.getBool(_keyDeviceCredential) ?? false;

  /// অ্যাপ থেকে বের হওয়ার কত সেকেন্ড পরে লক হবে (০ = সাথে সাথে)
  int get timeoutSeconds => _prefs?.getInt(_keyTimeout) ?? 0;

  bool get isLocked => isAppLockEnabled() && !_unlocked;

  void lockSession() {
    _unlocked = false;
    notifyListeners();
  }

  void unlockSession() {
    _unlocked = true;
    _backgroundTime = null;
    _fails = 0;
    _blockedUntil = null;
    notifyListeners();
    unawaited(ChatBubbles.cancelPrivate());
    final next = _afterUnlock;
    _afterUnlock = null;
    next?.call();
  }

  /// লক থাকলে খোলার পরে, না থাকলে এখনই (যেমন নোটিফিকেশন চেপে চ্যাট খোলা)
  void whenUnlocked(VoidCallback action) {
    if (isLocked) {
      _afterUnlock = action;
    } else {
      action();
    }
  }

  // ---------- অ্যাপ পেছনে যাওয়া / ফেরা ----------
  void onPaused() {
    if (!isAppLockEnabled() || !_unlocked) return;
    _backgroundTime = now();
    if (timeoutSeconds == 0) lockSession();
  }

  void onResumed() {
    final t = _backgroundTime;
    if (!isAppLockEnabled() || !_unlocked || t == null) return;
    _backgroundTime = null;
    if (now().difference(t).inSeconds >= timeoutSeconds) lockSession();
  }

  // ---------- সেটিং ----------
  Future<void> enableAppLock(String pin, {required bool biometric, required bool deviceCredential}) async {
    final p = _prefs ??= await SharedPreferences.getInstance();
    await p.setString(_keyPin, pin);
    await p.setBool(_keyBiometric, biometric);
    await p.setBool(_keyDeviceCredential, deviceCredential);
    await p.setBool(keyEnabled, true);
    unlockSession();
    // আগে থেকে দেখানো মেসেজ, ভাসমান চ্যাট আর আইকনের শর্টকাটের নামগুলো সরানো
    unawaited(ChatBubbles.hideHeads());
    unawaited(ChatBubbles.clearChats());
    unawaited(ChatBubbleMode.syncToServer());
  }

  Future<void> disableAppLock() async {
    final p = _prefs ??= await SharedPreferences.getInstance();
    await p.setBool(keyEnabled, false);
    await p.remove(_keyPin);
    await p.setBool(_keyBiometric, false);
    await p.setBool(_keyDeviceCredential, false);
    await AppHide.set(false); // পিন ছাড়া লুকানো অ্যাপ আর খোলা যেত না
    unlockSession();
    unawaited(ChatBubbleMode.syncToServer());
  }

  Future<void> setTimeoutSeconds(int seconds) async {
    await _prefs?.setInt(_keyTimeout, seconds);
    notifyListeners();
  }

  // ---------- খোলা ----------
  Future<bool> isBiometricsSupported() async {
    try {
      return await _auth.canCheckBiometrics || await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  /// ফোনের ফিঙ্গার/ফেস (সেটিং অনুযায়ী প্যাটার্ন/পিনও)। সফল হলে true; লক খোলা ডাকা জায়গার কাজ।
  Future<bool> authenticateWithBiometrics() async {
    if (!isAppLockEnabled() || !isBiometricEnabled()) return false;
    try {
      return await _auth.authenticate(
        localizedReason: trx('Unlock StudyMate', 'StudyMate খুলতে পরিচয় দিন'),
        options: AuthenticationOptions(stickyAuth: true, biometricOnly: !allowsDeviceCredential()),
      );
    } on PlatformException catch (e) {
      debugPrint('app lock auth: ${e.code}');
      return false;
    }
  }

  /// অনেকবার ভুল হলে আর কত সেকেন্ড অপেক্ষা (০ = চেষ্টা করা যাবে)
  int get waitSeconds {
    final t = _blockedUntil;
    if (t == null) return 0;
    final left = t.difference(now()).inSeconds;
    return left > 0 ? left : 0;
  }

  bool verifyPin(String pin) {
    if (waitSeconds > 0) return false;
    final stored = _prefs?.getString(_keyPin);
    if (stored != null && stored == pin) {
      _fails = 0;
      return true;
    }
    if (++_fails >= maxFails) {
      _fails = 0;
      _blockedUntil = now().add(const Duration(seconds: waitAfterFails));
    }
    return false;
  }
}
