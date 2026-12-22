import 'dart:async';

import 'package:chat_bubbles/chat_bubbles.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_lock_service.dart';
import 'study_chat/chat_bubble_mode.dart';

/// অ্যাপ লুকানো: হোম স্ক্রিনে StudyMate-এর বদলে "Calculator" আইকন, কোনো নোটিফিকেশন বা অ্যালার্ম নয়।
/// ক্যালকুলেটরে অ্যাপ লকের পিন লিখে = চাপলে অ্যাপ খোলে (main.dart, LockGate)। তাই অ্যাপ লক চালু থাকতেই হয়।
/// আইকন বদল আর রিমাইন্ডার থামানোর কাজ AppHide.kt-এ।
class AppHide {
  static const String prefKey = 'app_hidden_v1';
  static const MethodChannel _ch = MethodChannel('studymate/hide');

  static final ValueNotifier<bool> on = ValueNotifier(false);

  /// অ্যাপ চালুর সময় (AppLockService-এর পরে): সেটিং আর ফোনের আইকন না মিললে মিলিয়ে নেয়
  static Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    on.value = (p.getBool(prefKey) ?? false) && AppLockService().isAppLockEnabled();
    try {
      final icon = await _ch.invokeMethod<bool>('isOn') ?? false;
      if (icon != on.value) await _ch.invokeMethod<void>('set', {'on': on.value});
    } catch (e) {
      debugPrint('app hide: $e');
    }
  }

  /// ব্যর্থ হলে false (কিছুই বদলায় না)
  static Future<bool> set(bool value) async {
    if (value == on.value) return true;
    if (value && !AppLockService().isAppLockEnabled()) return false;
    final p = await SharedPreferences.getInstance();
    try {
      await p.setBool(prefKey, value);
      await _ch.invokeMethod<void>('set', {'on': value});
    } catch (e) {
      debugPrint('app hide: $e');
      await p.setBool(prefKey, !value);
      return false;
    }
    AppHide.on.value = value;
    if (value) {
      unawaited(ChatBubbles.hideHeads());
      unawaited(ChatBubbles.clearChats());
    }
    unawaited(ChatBubbleMode.syncToServer());
    return true;
  }
}
