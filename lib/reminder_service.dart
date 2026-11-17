import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_notification_service.dart';

/// বটে বলা সাধারণ রিমাইন্ডার ("৩০ মিনিট পরে মনে করিয়ে দিও পানি খেতে")।
/// ফোনেই থাকে (SharedPreferences), নির্দিষ্ট সময়ে নোটিফিকেশন বাজে। ইন্টারনেট লাগে না।
class BotReminder {
  final int id;
  final DateTime at;
  final String text;
  const BotReminder(this.id, this.at, this.text);

  Map<String, dynamic> toJson() => {'id': id, 'at': at.millisecondsSinceEpoch, 'text': text};
  factory BotReminder.fromJson(Map<String, dynamic> j) =>
      BotReminder((j['id'] as num).toInt(), DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()), j['text'] as String? ?? '');
}

class ReminderService {
  static const _key = 'bot_reminders_v1';
  static const _counterKey = 'bot_reminders_counter';
  static const _baseId = 880000; // অন্য নোটিফিকেশনের সাথে না মেলে

  static Future<List<BotReminder>> upcoming() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final all = <BotReminder>[];
    try {
      for (final e in jsonDecode(prefs.getString(_key) ?? '[]') as List) {
        all.add(BotReminder.fromJson(Map<String, dynamic>.from(e as Map)));
      }
    } catch (_) {}
    final live = all.where((r) => r.at.isAfter(now)).toList()..sort((a, b) => a.at.compareTo(b.at));
    if (live.length != all.length) await _save(prefs, live);
    return live;
  }

  static Future<void> _save(SharedPreferences prefs, List<BotReminder> list) =>
      prefs.setString(_key, jsonEncode([for (final r in list) r.toJson()]));

  static Future<BotReminder> add(DateTime at, String text, {String title = '⏰ রিমাইন্ডার'}) async {
    final prefs = await SharedPreferences.getInstance();
    final n = (prefs.getInt(_counterKey) ?? 0) + 1;
    await prefs.setInt(_counterKey, n);
    final r = BotReminder(_baseId + n % 10000, at, text.isEmpty ? 'রিমাইন্ডার' : text);
    try {
      await LocalNotificationService.scheduleNotification(
        id: r.id,
        title: title,
        body: r.text,
        scheduledDate: at,
        channelId: 'bot_reminders',
        channelName: 'Reminders',
        channelDescription: 'Reminders you asked the StudyMate bot for',
        enableVibration: true,
      );
    } catch (e) {
      debugPrint('Reminder schedule failed: $e');
      rethrow;
    }
    final list = await upcoming()
      ..add(r);
    await _save(prefs, list);
    return r;
  }

  static Future<void> cancel(int id) async {
    try {
      await LocalNotificationService.cancelNotification(id);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    final list = (await upcoming()).where((r) => r.id != id).toList();
    await _save(prefs, list);
  }
}
