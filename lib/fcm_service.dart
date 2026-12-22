import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'app_lock_service.dart';
import 'chat_screen.dart';
import 'language_manager.dart';
import 'main.dart'; // Import main to access the global scaffoldMessengerKey
import 'study_chat/chat_core.dart';
import 'study_chat/chat_bubble_mode.dart';
import 'package:chat_bubbles/chat_bubbles.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
    debugPrint("Handling background message: ${message.messageId}");
    // বাবল/চ্যাট হেড ব্যবহারকারীদের কাছে শুধু ডেটা আসে — নোটিফিকেশন আমরাই দেখাই
    if (message.data['type'] == 'chat' && message.data['dataOnly'] == 'true') {
      await ChatBubbleMode.showFromData(message.data);
    }
  } catch (e) {
    debugPrint("FCM background handler error: $e");
  }
}

class FcmService {
  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static bool _isInitialized = false;

  static Future<void> init() async {
    if (_isInitialized) return;

    try {
      // 1. Request notifications permissions
      NotificationSettings settings = await _messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      debugPrint('User granted permission: ${settings.authorizationStatus}');

      // 2. Set up background messaging handler
      FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

      // 3. Set up foreground message listeners
      // Study Chat-এর নোটিফিকেশনের জন্য আলাদা চ্যানেল (শব্দ + উপরে ভেসে ওঠা)
      try {
        await FlutterLocalNotificationsPlugin()
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(const AndroidNotificationChannel(
              'study_chat',
              'Study Chat',
              description: 'New messages in Study Chat',
              importance: Importance.high,
            ));
      } catch (e) {
        debugPrint('chat channel: $e');
      }

      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        debugPrint('Got a message whilst in the foreground!');
        debugPrint('Message data: ${message.data}');

        // সেই চ্যাট এখন খোলা থাকলে আলাদা করে জানানোর দরকার নেই
        if (message.data['type'] == 'chat' && message.data['chatId'] == ChatCore.openChatId) return;

        final lock = AppLockService();
        final private = message.data['type'] == 'chat' && lock.isAppLockEnabled();
        if (private && lock.isLocked) {
          ChatBubbleMode.showFromData(message.data);
          return;
        }

        final dataOnly = message.data['dataOnly'] == 'true';
        if (message.notification != null || dataOnly) {
          final title = private
              ? 'StudyMate'
              : message.notification?.title ?? message.data['title'] ?? 'StudyMate Notification';
          final body = private
              ? trx('You have a new message', 'নতুন মেসেজ এসেছে')
              : message.notification?.body ?? message.data['body'] ?? '';

          // Show foreground notification as a nice SnackBar using the global key
          scaffoldMessengerKey.currentState?.showSnackBar(
            SnackBar(
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(body),
                ],
              ),
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xFF4F46E5), // Indigo Theme Color
              duration: const Duration(seconds: 4),
              persist: false,
              action: message.data['type'] == 'chat'
                  ? SnackBarAction(label: 'Open', textColor: Colors.white, onPressed: () => _openFromMessage(message))
                  : null,
            ),
          );
        }
      });

      // 4. Set up message click handler when app is in background but open
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint('A new onMessageOpenedApp event was published!');
        _openFromMessage(message);
      });
      // অ্যাপ বন্ধ থাকা অবস্থায় নোটিফিকেশন চেপে খুললে
      final initial = await _messaging.getInitialMessage();
      if (initial != null) {
        Future.delayed(const Duration(seconds: 2), () => _openFromMessage(initial));
      }
      // বাবল/চ্যাট হেড/আমাদের নিজের নোটিফিকেশন চাপলে
      ChatBubbles.setOpenHandler(openChat);
      final launch = await ChatBubbles.launchChat();
      if (launch != null) {
        Future.delayed(const Duration(seconds: 2), () => openChat(launch));
      }

      _isInitialized = true;

      // 5. Setup Token Refresh Listener
      _messaging.onTokenRefresh.listen((newToken) {
        _saveTokenToDatabase(newToken);
      });

      // 6. Attempt to register/update current user token
      await syncToken();
    } catch (e) {
      debugPrint("Error initializing FCM: $e");
    }
  }

  /// Study Chat-এর নোটিফিকেশন চাপলে সেই চ্যাট খোলা
  static void _openFromMessage(RemoteMessage message) {
    if (message.data['type'] != 'chat') return;
    openChat(message.data);
  }

  /// chatId, chatName, isGroup, senderId দিয়ে চ্যাট খোলা
  static void openChat(Map<String, dynamic> d) => AppLockService().whenUnlocked(() => _pushChat(d));

  static void _pushChat(Map<String, dynamic> d) {
    final chatId = d['chatId']?.toString();
    if (chatId == null || chatId.isEmpty) return;
    if (ChatCore.openChatId == chatId) return;
    final isGroup = d['isGroup'] == true || d['isGroup'] == 'true';
    final name = d['chatName']?.toString();
    navigatorKey.currentState?.push(MaterialPageRoute(
      builder: (_) => ChatScreen(
        chatId: chatId,
        chatName: (name == null || name.isEmpty) ? 'Study Chat' : name,
        receiverId: isGroup ? null : d['senderId']?.toString(),
        isGroupChat: isGroup,
      ),
    ));
  }

  /// Sync/Save the current FCM token to the current user's profile in Firestore
  static Future<void> syncToken() async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    String? token;
    try {
      if (kIsWeb) {
        // VAPID key is required for Web Push notifications.
        // Users can replace this with their actual VAPID key from Firebase Console -> Cloud Messaging.
        token = await _messaging.getToken(
          vapidKey: 'BOfaO-2E1N4FqZ6W_c_T5l-8_g-m1VnWqPjVn4w-1_placeholder_vapid_key',
        );
      } else {
        token = await _messaging.getToken();
      }
    } catch (e) {
      debugPrint("FCM get token error (with vapidKey): $e. Trying default getToken...");
      try {
        token = await _messaging.getToken();
      } catch (err) {
        debugPrint("FCM default getToken error: $err");
      }
    }

    if (token != null) {
      await _saveTokenToDatabase(token);
    }
    await ChatBubbleMode.syncToServer();
  }

  static Future<void> _saveTokenToDatabase(String token) async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).update({
        'fcmToken': token,
        'lastTokenUpdate': FieldValue.serverTimestamp(),
      });
      debugPrint("FCM Token saved successfully for user ${user.uid}: $token");
    } catch (e) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'fcmToken': token,
          'lastTokenUpdate': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        debugPrint("FCM Token merged successfully for user ${user.uid}: $token");
      } catch (err) {
        debugPrint("Error saving FCM Token to database: $err");
      }
    }
  }
}
