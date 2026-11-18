import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../language_manager.dart';

/// Study Chat-এর সাধারণ কাজ: যেকোনো চ্যাটে মেসেজ পাঠানো, পড়া/পৌঁছানোর হিসাব, "লিখছে…"।
class ChatCore {
  /// এখন কোন চ্যাট খোলা আছে (নোটিফিকেশন দেখানোর সময় সেই চ্যাটের মেসেজ বাদ দিতে)
  static String? openChatId;

  static DocumentReference<Map<String, dynamic>> chatRef(String chatId) =>
      FirebaseFirestore.instance.collection('chats').doc(chatId);

  /// তালিকা/নোটিফিকেশনে দেখানোর ছোট লেখা
  static String preview(String type, String content, {String? question}) {
    switch (type) {
      case 'image':
        return trx('📷 Photo', '📷 ছবি');
      case 'file':
        return trx('📄 File', '📄 ফাইল');
      case 'audio':
        return trx('🎤 Voice message', '🎤 ভয়েস মেসেজ');
      case 'sticker':
        return content;
      case 'poll':
        return '📊 ${question ?? trx('Poll', 'ভোট')}';
      default:
        return content;
    }
  }

  /// [chatId]-তে একটা মেসেজ লেখে, চ্যাটের শেষ মেসেজ আর অন্যদের না-পড়া সংখ্যা বাড়ায়।
  /// [fields]-এ type/content ছাড়া বাকি সব (fileName, durationMs, poll, forwarded, reply…)।
  static Future<void> send(String chatId, {required String type, required String content, Map<String, dynamic> fields = const {}}) async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    final ref = chatRef(chatId);
    final writes = <Future>[];
    writes.add(ref.collection('messages').add({
      'senderId': u.uid,
      'senderName': u.displayName ?? 'User',
      'content': content,
      'type': type,
      'timestamp': FieldValue.serverTimestamp(),
      ...fields,
    }));
    var participants = <String>[];
    try {
      participants = List<String>.from((await ref.get(const GetOptions(source: Source.cache))).data()?['participants'] ?? []);
    } catch (_) {}
    if (participants.isEmpty) {
      participants = List<String>.from((await ref.get()).data()?['participants'] ?? []);
    }
    final now = Timestamp.now();
    writes.add(ref.update({
      'lastMessage': preview(type, content, question: (fields['poll'] as Map?)?['question'] as String?),
      'lastMessageTimestamp': FieldValue.serverTimestamp(),
      'lastSenderId': u.uid,
      // পাঠানোর সাথে সাথে নিজের পড়া/পৌঁছানো
      'lastRead.${u.uid}': now,
      'lastDelivered.${u.uid}': now,
      'typing.${u.uid}': FieldValue.delete(),
      for (final p in participants)
        if (p != u.uid) 'unreadCount.$p': FieldValue.increment(1),
    }));
    await Future.wait(writes);
  }

  // ---------------- পৌঁছানো / দেখা ----------------

  /// চ্যাট খুলে দেখলে: পড়া + পৌঁছানো দুটোই এখন পর্যন্ত
  static Future<void> markRead(String chatId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final now = Timestamp.now();
    try {
      await chatRef(chatId).update({'lastRead.$uid': now, 'lastDelivered.$uid': now, 'unreadCount.$uid': 0});
    } catch (e) {
      debugPrint('markRead: $e');
    }
  }

  /// চ্যাটের তালিকা খুললে: যে চ্যাটে নতুন মেসেজ এসেছে সেখানে "পৌঁছেছে"
  static Future<void> markDelivered(String chatId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await chatRef(chatId).update({'lastDelivered.$uid': Timestamp.now()});
    } catch (_) {}
  }

  static DateTime? _ts(Map<String, dynamic> chat, String field, String uid) =>
      ((chat[field] as Map?)?[uid] as Timestamp?)?.toDate();

  /// আমার একটা মেসেজের অবস্থা: 0 = পাঠানো, 1 = পৌঁছেছে, 2 = দেখেছে (১-১ চ্যাট)
  static int statusFor(DateTime? sentAt, Map<String, dynamic> chat, String otherUid) {
    if (sentAt == null) return 0;
    final read = _ts(chat, 'lastRead', otherUid);
    if (read != null && !read.isBefore(sentAt)) return 2;
    final del = _ts(chat, 'lastDelivered', otherUid) ?? read;
    if (del != null && !del.isBefore(sentAt)) return 1;
    return 0;
  }

  /// গ্রুপে কারা দেখেছে (আমি বাদে)
  static List<String> seenBy(DateTime? sentAt, Map<String, dynamic> chat, String senderUid) {
    if (sentAt == null) return const [];
    final out = <String>[];
    for (final p in List<String>.from(chat['participants'] ?? [])) {
      if (p == senderUid) continue;
      final r = _ts(chat, 'lastRead', p);
      if (r != null && !r.isBefore(sentAt)) out.add(p);
    }
    return out;
  }

  // ---------------- "লিখছে…" ----------------

  /// যাদের "লিখছে" সময় গত ৭ সেকেন্ডের মধ্যে (আমি বাদে)
  static List<String> typingUids(Map<String, dynamic> chat, String me) {
    final now = DateTime.now();
    final out = <String>[];
    (chat['typing'] as Map?)?.forEach((k, v) {
      if (k == me || v is! Timestamp) return;
      if (now.difference(v.toDate()).inSeconds.abs() < 7) out.add(k as String);
    });
    return out;
  }
}

/// লেখার সময় চ্যাটে "লিখছে" জানায় (৩ সেকেন্ডে একবার), থামলে ৫ সেকেন্ড পরে মুছে দেয়।
class TypingNotifier {
  final String chatId;
  TypingNotifier(this.chatId);

  DateTime? _sentAt;
  Timer? _stop;

  void onText(String text) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    if (text.trim().isEmpty) {
      clear();
      return;
    }
    final now = DateTime.now();
    if (_sentAt == null || now.difference(_sentAt!).inSeconds >= 3) {
      _sentAt = now;
      ChatCore.chatRef(chatId).update({'typing.$uid': Timestamp.now()}).catchError((_) {});
    }
    _stop?.cancel();
    _stop = Timer(const Duration(seconds: 5), clear);
  }

  void clear() {
    _stop?.cancel();
    if (_sentAt == null) return;
    _sentAt = null;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    ChatCore.chatRef(chatId).update({'typing.$uid': FieldValue.delete()}).catchError((_) {});
  }
}
