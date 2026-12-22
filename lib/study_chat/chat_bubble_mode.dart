import 'package:chat_bubbles/chat_bubbles.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_hide_service.dart';

/// Study Chat-এর ভাসমান চ্যাট কোন ধরনের হবে: 'off' | 'bubbles' | 'heads'
/// ফোনে (SharedPreferences) রাখা হয়, আর সার্ভার জানতে users/{uid}.chatBubbleMode-এ।
class ChatBubbleMode {
  static const String prefKey = 'chat_bubble_mode';
  static const List<String> all = ['off', 'bubbles', 'heads'];

  static Future<String> get() async {
    try {
      final p = await SharedPreferences.getInstance();
      final m = p.getString(prefKey) ?? 'off';
      return all.contains(m) ? m : 'off';
    } catch (_) {
      return 'off';
    }
  }

  /// অ্যাপ লক চালু কি না। ব্যাকগ্রাউন্ডের আলাদা isolate-এও ঠিক মান পেতে ফোন থেকে নতুন করে পড়ে।
  static Future<bool> appLockOn() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      return p.getBool('app_lock_enabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _hidden() async =>
      (await SharedPreferences.getInstance()).getBool(AppHide.prefKey) ?? false;

  static Future<void> set(String mode) async {
    if (!all.contains(mode)) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(prefKey, mode);
    if (mode != 'heads') await ChatBubbles.hideHeads();
    await syncToServer(mode);
  }

  /// সার্ভারকে জানানো (লগইনের পরেও একবার ডাকা হয়, যাতে অন্য ফোনের পুরনো মান না থাকে)
  static Future<void> syncToServer([String? mode]) async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      mode ??= await get();
      // 'off' হলে সার্ভার মেসেজের লেখাসহ নোটিফিকেশন পাঠায়, যেটা অ্যাপ লুকাতে পারে না।
      // লক চালু থাকলে তাই 'heads' জানাই: তখন শুধু ডেটা আসে, আর কী দেখাবে তা অ্যাপ ঠিক করে।
      // অ্যাপ লুকানো থাকলেও একই কারণে (তখন অ্যাপ লকও চালু থাকে)।
      if (mode == 'off' && await appLockOn()) mode = 'heads';
      await FirebaseFirestore.instance.collection('users').doc(uid).set({'chatBubbleMode': mode}, SetOptions(merge: true));
    } catch (_) {}
  }

  /// FCM-এর ডেটা থেকে নোটিফিকেশন + (বাছাই অনুযায়ী) বাবল বা চ্যাট হেড দেখানো।
  /// ব্যাকগ্রাউন্ডে (অ্যাপ বন্ধ থাকলেও) চলে।
  static Future<void> showFromData(Map<String, dynamic> d) async {
    final locked = await appLockOn(); // prefs নতুন করে পড়ে, তাই আগে
    if (locked && await _hidden()) return; // অ্যাপ লুকানো: কোনো চিহ্নও নয়
    final mode = await get();
    String lang = 'en';
    try {
      lang = (await SharedPreferences.getInstance()).getString('app_language') ?? 'en';
    } catch (_) {}
    if (locked) {
      // নাম, লেখা, ছবি, বাবল, শব্দ কিছুই নয়: শুধু আইকনের কোণের চিহ্ন
      await ChatBubbles.showPrivate({
        'text': lang == 'bn' ? 'নতুন মেসেজ এসেছে' : 'You have a new message',
        'chatId': '${d['chatId'] ?? ''}',
        'chatName': '${d['chatName'] ?? ''}',
        'senderId': '${d['senderId'] ?? ''}',
        'isGroup': '${d['isGroup'] ?? 'false'}',
      });
      return;
    }
    await ChatBubbles.show({
      'chatId': '${d['chatId'] ?? ''}',
      'chatName': '${d['chatName'] ?? ''}',
      'title': '${d['title'] ?? ''}',
      'sender': '${d['sender'] ?? ''}',
      'body': '${d['body'] ?? ''}',
      'senderId': '${d['senderId'] ?? ''}',
      'photoUrl': '${d['photoUrl'] ?? ''}',
      'isGroup': '${d['isGroup'] ?? 'false'}',
      'mode': mode,
      'me': lang == 'bn' ? 'আমি' : 'You',
    });
  }

  // ---------- কোন চ্যাট এখন চোখের সামনে খোলা ----------
  static String? _open;
  static AppLifecycleListener? _life;

  /// চ্যাট স্ক্রিন খুললে/বন্ধ হলে ডাকা হয়। অ্যাপ পেছনে গেলে "খোলা নেই" ধরা হয়,
  /// যাতে তখন আসা মেসেজের নোটিফিকেশন/বাবল দেখা যায়।
  static void setOpen(String? chatId) {
    _open = chatId;
    _life ??= AppLifecycleListener(
      onPause: () => ChatBubbles.setOpenChat(null),
      onResume: () => _tellNative(_open),
    );
    _tellNative(chatId);
  }

  static Future<void> _tellNative(String? chatId) async {
    // বাবল মোডে নোটিফিকেশন মুছলে বাবলও চলে যায়, তাই তখন মুছি না
    final mode = await get();
    await ChatBubbles.setOpenChat(chatId, cancel: mode != 'bubbles');
  }
}
