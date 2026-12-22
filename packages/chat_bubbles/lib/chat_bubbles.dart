import 'package:flutter/services.dart';

/// Study Chat-এর ভাসমান চ্যাট (Android Bubbles / Chat Heads)-এর Dart অংশ।
/// Android ছাড়া অন্য প্ল্যাটফর্মে সব কিছু চুপচাপ কিছু না করে ফিরে যায়।
class ChatBubbles {
  static const MethodChannel _ch = MethodChannel('studymate/chat_bubbles');

  /// নোটিফিকেশন / বাবল / হেড চাপলে কোন চ্যাট খুলতে হবে তা জানানো হয়
  static void setOpenHandler(void Function(Map<String, dynamic> chat) onOpen) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'openChat' && call.arguments is Map) {
        onOpen(Map<String, dynamic>.from(call.arguments as Map));
      }
      return null;
    });
  }

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  /// keys: chatId, chatName, title, sender, body, senderId, photoUrl, isGroup ('true'/'false'),
  /// mode ('off' | 'bubbles' | 'heads'), me
  static Future<void> show(Map<String, String> data) => _call<void>('show', data);

  /// অ্যাপ লক চালু থাকলে: নাম বা লেখা ছাড়া একটাই নীরব নোটিফিকেশন (শুধু আইকনের কোণের চিহ্নের জন্য)
  static Future<void> showPrivate(Map<String, String> data) => _call<void>('showPrivate', data);
  static Future<void> cancelPrivate() => _call<void>('cancelPrivate');

  /// আগে দেখানো চ্যাট নোটিফিকেশন আর অ্যাপ আইকনের চ্যাট-শর্টকাট মুছে ফেলা
  static Future<void> clearChats() => _call<void>('clearChats');

  /// অ্যাপটা কোনো চ্যাট খোলার জন্য চালু হলে সেই চ্যাট (একবারই পাওয়া যায়)
  static Future<Map<String, dynamic>?> launchChat() async {
    final r = await _call<Object>('getLaunchChat');
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  static Future<void> setOpenChat(String? chatId, {bool cancel = true}) =>
      _call<void>('setOpenChat', {'chatId': chatId, 'cancel': cancel});

  static Future<void> hideHeads() => _call<void>('hideHeads');

  /// ফোন অ্যাপটাকে পেছনে "জমিয়ে" (freeze) না রাখার অনুমতি আছে কি না।
  /// না থাকলে কিছু ফোনে (যেমন MEIZU) অ্যাপ থেকে বের হওয়ার পরে আসা মেসেজ হারিয়ে যায়।
  static Future<bool> backgroundAllowed() async => await _call<bool>('backgroundAllowed') ?? true;
  static Future<void> requestBackground() => _call<void>('requestBackground');

  static Future<bool> canDrawOverlays() async => await _call<bool>('canDrawOverlays') ?? false;
  static Future<void> requestOverlay() => _call<void>('requestOverlay');

  static Future<bool> bubblesSupported() async => await _call<bool>('bubblesSupported') ?? false;
  static Future<bool> bubblesAllowed() async => await _call<bool>('bubblesAllowed') ?? false;
  static Future<void> openBubbleSettings() => _call<void>('openBubbleSettings');
}
