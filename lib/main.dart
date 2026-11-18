import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'firebase_options.dart';
import 'splash_screen.dart'; // Corrected import path (Assuming file is now in lib folder)
import 'theme_manager.dart';
import 'language_manager.dart';
import 'local_notification_service.dart';
import 'fcm_service.dart';
import 'app_lock_service.dart';
import 'app_lock_screen.dart';
import 'sleep_timer_service.dart';
import 'prayer_timer_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:chat_bubbles/chat_bubbles.dart';
import 'chat_screen.dart';

// Global key for context-less notifications
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  // Ensure that Flutter binding is initialized
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }

    // Configure Firestore offline persistence globally
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
      cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
    );
  } catch (e) {
    debugPrint("Firebase Initialization Error: $e");
  }

  // Initialize Date formatting locales
  try {
    await initializeDateFormatting();
  } catch (e) {
    debugPrint("DateFormatting Initialization Error: $e");
  }

  // Load the stored theme preference before running the app
  try {
    await ThemeManager().loadTheme();
  } catch (e) {
    debugPrint("ThemeManager Initialization Error: $e");
  }

  // Initialize Language Manager
  try {
    await LanguageManager().init();
  } catch (e) {
    debugPrint("LanguageManager Initialization Error: $e");
  }
  
  // Initialize Local Notifications
  try {
    await LocalNotificationService.init();
  } catch (e) {
    debugPrint("LocalNotificationService Initialization Error: $e");
  }

  // Initialize FCM (Web/Mobile Push)
  try {
    await FcmService.init();
  } catch (e) {
    debugPrint("FcmService Initialization Error: $e");
  }

  // Initialize App Lock Service
  try {
    await AppLockService().init();
  } catch (e) {
    debugPrint("AppLockService Initialization Error: $e");
  }

  runApp(const StudyMateApp());
}

class StudyMateApp extends StatefulWidget {
  const StudyMateApp({super.key});

  @override
  State<StudyMateApp> createState() => _StudyMateAppState();
}

class _StudyMateAppState extends State<StudyMateApp> with WidgetsBindingObserver {
  bool _isLockingScreenActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    // Initially lock the session on fresh launch if app lock is enabled
    if (AppLockService().isAppLockEnabled()) {
      AppLockService().lockSession();
    }
    // Start global sleep timer service
    SleepTimerService().start();
    
    // Start global prayer timer service
    PrayerTimerService().start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SleepTimerService().stop();
    PrayerTimerService().stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final lockService = AppLockService();
    if (!lockService.isAppLockEnabled()) return;

    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      lockService.markBackgroundTime();
    } else if (state == AppLifecycleState.resumed) {
      if (lockService.shouldLockOnResume()) {
        _showLockScreen();
      }
    }
  }

  void _showLockScreen() {
    if (_isLockingScreenActive) return;
    _isLockingScreenActive = true;
    
    navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (context) => AppLockScreen(
          mode: AppLockMode.unlock,
          onSuccess: () {
            AppLockService().unlockSession();
            _isLockingScreenActive = false;
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ThemeManager(), LanguageManager()]),
      builder: (context, _) {
        final lockService = AppLockService();
        final bool showLockOnStartup = lockService.isAppLockEnabled() && !lockService.isSessionUnlocked;
        ThemeManager().appIsBengali = LanguageManager().isBengali;

        return MaterialApp(
          title: 'StudyMate',
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: scaffoldMessengerKey,
          navigatorKey: navigatorKey,
          theme: ThemeManager().currentThemeData,
          // অ্যাপের ভেতরের লেখার আকার (Profile → লেখার আকার ও ফন্ট)
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            final system = mq.textScaler.scale(14) / 14;
            return MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear((system * ThemeManager().textScale).clamp(0.8, 1.6))),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: showLockOnStartup
              ? AppLockScreen(
                  mode: AppLockMode.unlock,
                  onSuccess: () {
                    lockService.unlockSession();
                    navigatorKey.currentState?.pushReplacement(
                      MaterialPageRoute(builder: (context) => const SplashScreen()),
                    );
                  },
                )
              : const SplashScreen(),
        );
      },
    );
  }
}

/// Android Bubbles-এর ছোট জানালায় চলা আলাদা অ্যাপ: শুধু একটা চ্যাট দেখায়।
/// (ChatBubbleActivity.kt এই এন্ট্রিপয়েন্ট চালায়)
@pragma('vm:entry-point')
Future<void> bubbleMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    }
  } catch (e) {
    debugPrint('bubble firebase: $e');
  }
  try {
    await initializeDateFormatting();
    await ThemeManager().loadTheme();
    await LanguageManager().init();
  } catch (e) {
    debugPrint('bubble init: $e');
  }
  Map<String, dynamic>? chat = await ChatBubbles.launchChat();
  try {
    // লগইন তথ্য ফোন থেকে লোড হওয়া পর্যন্ত অপেক্ষা
    await FirebaseAuth.instance.authStateChanges().first.timeout(const Duration(seconds: 5));
  } catch (_) {}
  runApp(_BubbleChatApp(chat: chat));
}

class _BubbleChatApp extends StatefulWidget {
  final Map<String, dynamic>? chat;
  const _BubbleChatApp({this.chat});

  @override
  State<_BubbleChatApp> createState() => _BubbleChatAppState();
}

class _BubbleChatAppState extends State<_BubbleChatApp> {
  Map<String, dynamic>? _chat;

  @override
  void initState() {
    super.initState();
    _chat = widget.chat;
    // একই বাবল জানালায় অন্য চ্যাটের ইন্টেন্ট এলে
    ChatBubbles.setOpenHandler((c) => setState(() => _chat = c));
  }

  @override
  Widget build(BuildContext context) {
    final c = _chat;
    final isGroup = c?['isGroup'] == true || c?['isGroup'] == 'true';
    final name = c?['chatName']?.toString();
    return ListenableBuilder(
      listenable: Listenable.merge([ThemeManager(), LanguageManager()]),
      builder: (context, _) {
        ThemeManager().appIsBengali = LanguageManager().isBengali;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: scaffoldMessengerKey,
          navigatorKey: navigatorKey,
          theme: ThemeManager().currentThemeData,
          home: (c == null || FirebaseAuth.instance.currentUser == null)
              ? Scaffold(body: Center(child: Text(trx('Open StudyMate to sign in', 'সাইন ইন করতে StudyMate খুলুন'))))
              : ChatScreen(
                  key: ValueKey(c['chatId']),
                  chatId: c['chatId'].toString(),
                  chatName: (name == null || name.isEmpty) ? 'Study Chat' : name,
                  receiverId: isGroup ? null : c['senderId']?.toString(),
                  isGroupChat: isGroup,
                ),
        );
      },
    );
  }
}
