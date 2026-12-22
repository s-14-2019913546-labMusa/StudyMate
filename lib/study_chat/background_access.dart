import 'package:chat_bubbles/chat_bubbles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../language_manager.dart';

const _askedKey = 'chat_background_asked_v1';

/// "মেসেজ সাথে সাথে আনো": KeepAliveService.kt চালু/বন্ধ (কী-টা সেখানেও পড়া হয়)
class MessageKeepAlive {
  static const String prefKey = 'chat_keep_alive';

  static Future<bool> isOn() async => (await SharedPreferences.getInstance()).getBool(prefKey) ?? false;

  static Future<void> set(bool on) async {
    await (await SharedPreferences.getInstance()).setBool(prefKey, on);
    try {
      await const MethodChannel('studymate/hide').invokeMethod<void>('syncKeepAlive');
    } catch (e) {
      debugPrint('keep alive: $e');
    }
  }
}

/// কিছু ফোন অ্যাপ থেকে বের হওয়ার পরপরই অ্যাপকে জমিয়ে ফেলে, তখন আসা মেসেজ হারিয়ে যায়।
/// চ্যাট তালিকা প্রথমবার খুললে একবারই অনুমতি চায়; পরে Profile → চ্যাট বাবল থেকেও দেওয়া যায়।
Future<void> askBackgroundAccessOnce(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_askedKey) == true || await ChatBubbles.backgroundAllowed()) return;
  if (!context.mounted) return;
  await prefs.setBool(_askedKey, true);
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(trx('Get messages every time', 'সব মেসেজ যেন ঠিকমতো আসে')),
      content: Text(trx(
          'Your phone can pause StudyMate a few seconds after you leave it, and messages sent then are lost. Tap Continue, then Allow. It may use a little more battery.',
          'অ্যাপ থেকে বের হওয়ার কিছুক্ষণ পরেই ফোন StudyMate-কে থামিয়ে দিতে পারে, তখন আসা মেসেজের নোটিফিকেশন হারিয়ে যায়। "এগিয়ে যান" চেপে পরের জানালায় অনুমতি দিন। এতে ব্যাটারি সামান্য বেশি লাগতে পারে।')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(trx('Not now', 'এখন না'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(trx('Continue', 'এগিয়ে যান'))),
      ],
    ),
  );
  if (ok == true) await ChatBubbles.requestBackground();
}
