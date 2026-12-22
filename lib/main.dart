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
import 'app_hide_service.dart';
import 'calculator_disguise.dart';
import 'sleep_timer_service.dart';
import 'prayer_timer_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:chat_bubbles/chat_bubbles.dart';
import 'chat_screen.dart';
import 'package:flutter/services.dart';
import 'login_screen.dart';
import 'study_chat/chat_bubble_mode.dart';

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

  // Initialize App Lock Service (before FCM: a tapped notification must wait for the lock)
  try {
    await AppLockService().init();
    await AppHide.init();
  } catch (e) {
    debugPrint("AppLockService Initialization Error: $e");
  }

  // Initialize FCM (Web/Mobile Push)
  try {
    await FcmService.init();
  } catch (e) {
    debugPrint("FcmService Initialization Error: $e");
  }

  runApp(const StudyMateApp());
}

class StudyMateApp extends StatefulWidget {
  const StudyMateApp({super.key});

  @override
  State<StudyMateApp> createState() => _StudyMateAppState();
}

class _StudyMateAppState extends State<StudyMateApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    // Initially lock the session on fresh launch if app lock is enabled
    if (AppLockService().isAppLockEnabled()) {
      AppLockService().lockSession();
    }
    AppLockService().addListener(_syncRecents);
    _syncRecents();
    // Start global sleep timer service
    SleepTimerService().start();
    
    // Start global prayer timer service
    PrayerTimerService().start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppLockService().removeListener(_syncRecents);
    SleepTimerService().stop();
    PrayerTimerService().stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      AppLockService().onPaused();
    } else if (state == AppLifecycleState.resumed) {
      AppLockService().onResumed();
    }
  }

  /// লক থাকলে Back চাপলে অ্যাপ থেকে বের হয়, ভেতরের পেজ বদলায় না
  @override
  Future<bool> didPopRoute() async {
    if (!AppLockService().isLocked) return false;
    await SystemNavigator.pop();
    return true;
  }

  bool? _recentsHidden;

  /// লক চালু থাকলে "সাম্প্রতিক অ্যাপ" তালিকায় ভেতরের ছবি দেখায় না (Android 13+)
  void _syncRecents() {
    final on = AppLockService().isAppLockEnabled();
    if (_recentsHidden == on) return;
    _recentsHidden = on;
    const MethodChannel('studymate/screen').invokeMethod<void>('hideRecents', {'on': on}).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ThemeManager(), LanguageManager(), AppHide.on]),
      builder: (context, _) {
        ThemeManager().appIsBengali = LanguageManager().isBengali;

        return MaterialApp(
          title: AppHide.on.value ? 'Calculator' : 'StudyMate',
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
              // AppBar ছাড়া পেজেও ওপরের আইকন দেখা যায় (AppBar থাকলে তারটাই চলে)
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: ThemeManager.statusBarFor(Theme.of(context).brightness),
                child: LockGate(child: child ?? const SizedBox.shrink()),
              ),
            );
          },
          home: const SplashScreen(),
        );
      },
    );
  }
}

/// লক থাকলে পুরো অ্যাপের (সব পেজ, ডায়ালগ, নোটিফিকেশন থেকে খোলা চ্যাট) ওপরে লক স্ক্রিন বসায়।
class LockGate extends StatelessWidget {
  final Widget child;
  const LockGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLockService(),
      child: child,
      builder: (context, inner) {
        final locked = AppLockService().isLocked;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: locked,
              child: ExcludeSemantics(excluding: locked, child: inner),
            ),
            if (locked)
              // নিজের Navigator আর ScaffoldMessenger, যাতে ভেতরের কিছু এর ওপরে না আসে
              HeroControllerScope.none(
                child: ScaffoldMessenger(
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (context) => AppHide.on.value
                          ? CalculatorDisguise(
                              onPin: (pin) {
                                final ok = AppLockService().verifyPin(pin);
                                if (ok) AppLockService().unlockSession();
                                return ok;
                              },
                              onLongEquals: () =>
                                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => _lockScreen())),
                            )
                          : _lockScreen(),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  static Widget _lockScreen() => AppLockScreen(
        mode: AppLockMode.unlock,
        onSuccess: AppLockService().unlockSession,
        onForgotPin: _logOutAndReset,
      );

  /// পিন ভুলে গেলে: আগে লগ আউট, তারপর লক বন্ধ
  static Future<void> _logOutAndReset() async {
    await FirebaseAuth.instance.signOut();
    navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
    await AppLockService().disableAppLock();
  }
}

/// Android Bubble বা Chat Head-এর ছোট জানালায় চলা আলাদা অ্যাপ: শুধু একটা চ্যাট দেখায়।
/// (ChatBubbleActivity.kt আর ChatWindowActivity.kt এই এন্ট্রিপয়েন্ট চালায়)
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
  final locked = await ChatBubbleMode.appLockOn();
  runApp(_BubbleChatApp(chat: chat, locked: locked));
}

class _BubbleChatApp extends StatefulWidget {
  final Map<String, dynamic>? chat;
  final bool locked; // অ্যাপ লক চালু থাকলে বাবলে চ্যাট দেখানো হয় না
  const _BubbleChatApp({this.chat, this.locked = false});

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

  /// Chat Head-এর জানালা (Android Bubble হলে ফোন নিজেই জানালা বানায়)
  late final bool _window = widget.chat?['window'] == true;

  /// ওপরে ফাঁকা জায়গায় পেছনের অ্যাপ আর হেড দেখা যায়; সেখানে চাপলে জানালা বন্ধ
  Widget _panel(BuildContext context, Widget child) {
    final mq = MediaQuery.of(context);
    final gap = (mq.size.height * 0.25).clamp(0.0, 108.0);
    return Column(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: SystemNavigator.pop,
          child: SizedBox(height: gap, width: double.infinity),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            child: MediaQuery(
              data: mq.removePadding(removeTop: true).copyWith(size: Size(mq.size.width, mq.size.height - gap)),
              child: child,
            ),
          ),
        ),
      ],
    );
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
          color: Colors.transparent,
          builder: (context, child) => _window ? _panel(context, child!) : child!,
          home: widget.locked
              ? Scaffold(body: Center(child: Text(trx('App Lock is on. Open StudyMate.', 'অ্যাপ লক চালু আছে। StudyMate খুলুন।'))))
              : (c == null || FirebaseAuth.instance.currentUser == null)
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
