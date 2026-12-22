import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'daily_routine.dart';
import 'language_manager.dart';
import 'islamic_service.dart';
import 'bengali_date_helper.dart';
import 'calendar_screen.dart';
import 'todays_tasks_screen.dart';
import 'gamification_service.dart';
import 'task_details_screen.dart';
import 'tools_screen.dart';
import 'profile_screen.dart'; // Profile স্ক্রিন ইমপোর্ট
import 'shared_task_form.dart';
// নতুন ফাইলটি ইমপোর্ট করা হলো
import 'social_hub_screen.dart';
import 'notifications_hub_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'local_notification_service.dart';
import 'update_service.dart';
import 'widgets/undo_snackbar.dart';
import 'quick_add_task.dart';
import 'nightly_summary_service.dart';
import 'task_notification_actions.dart';
import 'home_widget_service.dart';
import 'widgets/skeleton.dart';
import 'weekly_overview_screen.dart';
import 'daily_review_screen.dart';
import 'study_habits_service.dart';
import 'weekly_report_screen.dart';
import 'focus_hub_screen.dart';
import 'bot_chat_screen.dart';

class DashboardRoutineData {
  final DailyRoutine? localRoutine;
  final List<Task> partnerTasks;
  DashboardRoutineData({this.localRoutine, this.partnerTasks = const []});
}

// ==========================================
// 4. Dashboard Screen (ড্যাশবোর্ড স্ক্রিন)
// ==========================================
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  final User? user = FirebaseAuth.instance.currentUser;
  String get _todayDateFormatted => DateFormat(
    'EEEE, d MMMM',
    LanguageManager().currentLanguage,
  ).format(DateTime.now());
  final String _todayDocId = DateFormat(
    'yyyy-MM-dd',
  ).format(DateTime.now()); // e.g., "2023-10-27"

  DailyRoutine? _currentRoutine;
  List<Task> _partnerTasks = [];
  bool _isLoadingRoutine = true;
  int _bottomNavIndex = 0; // বটম নেভিগেশন বারের ইনডেক্স
  int _currentStreak = 0;
  Timer? _breathingTimer;
  Timer? _missedTasksSnoozeTimer;
  StreamSubscription<DashboardRoutineData>? _routineSubscription;

  bool _hasWeeklyTasksForToday = false;
  List<Task> _todayWeeklyTasks = [];

  bool _hasDailyTasksForToday = false;
  List<Task> _todayDailyScheduledTasks = [];

  Future<void> _checkWeeklyTasksForToday() async {
    if (user == null) return;
    try {
      final todayDocId = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final prefs = await SharedPreferences.getInstance();
      final isAlreadyImported =
          prefs.getBool('weekly_imported_$todayDocId') ?? false;
      if (isAlreadyImported) {
        if (mounted) {
          setState(() {
            _hasWeeklyTasksForToday = false;
            _todayWeeklyTasks = [];
          });
        }
        return;
      }

      final dayOfWeek = DateFormat('EEEE').format(DateTime.now());
      final weeklySnap = await FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('weeklyRoutines')
          .doc(dayOfWeek)
          .collection('tasks')
          .get();

      if (weeklySnap.docs.isNotEmpty) {
        final List<Task> tasks = weeklySnap.docs.map((doc) {
          return Task.fromMap(doc.data(), doc.id);
        }).toList();

        if (mounted) {
          setState(() {
            _hasWeeklyTasksForToday = true;
            _todayWeeklyTasks = tasks;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _hasWeeklyTasksForToday = false;
            _todayWeeklyTasks = [];
          });
        }
      }
    } catch (e) {
      debugPrint("Error checking weekly tasks: $e");
    }
  }

  Future<void> _importWeeklyTasks() async {
    if (user == null || _todayWeeklyTasks.isEmpty) return;

    try {
      final todayDocId = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final docRef = FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('dailyRoutines')
          .doc(todayDocId);

      final importedTasks = _todayWeeklyTasks.map((t) {
        final now = DateTime.now();
        DateTime? newStart;
        DateTime? newEnd;
        if (t.startTime != null) {
          newStart = DateTime(
            now.year,
            now.month,
            now.day,
            t.startTime!.hour,
            t.startTime!.minute,
          );
        }
        if (t.endTime != null) {
          newEnd = DateTime(
            now.year,
            now.month,
            now.day,
            t.endTime!.hour,
            t.endTime!.minute,
          );
        }

        int duration = t.totalDurationMinutes;
        if (duration <= 0 && newStart != null && newEnd != null) {
          final computed = newEnd.difference(newStart).inMinutes;
          if (computed > 0) {
            duration = computed;
          }
        }

        return t
            .copyWith(
              title: '[WR] ${t.title}',
              subject: t.subject != null
                  ? '[WR] ${t.subject}'
                  : '[WR] ${t.title}',
              startTime: newStart,
              endTime: newEnd,
              totalDurationMinutes: duration,
            )
            .toMap();
      }).toList();

      final snapshot = await docRef.get();
      if (snapshot.exists) {
        await docRef.update({'tasks': FieldValue.arrayUnion(importedTasks)});
      } else {
        final newRoutine = DailyRoutine(
          id: todayDocId,
          userId: user!.uid,
          date: DateTime.now(),
          tasks: importedTasks.map((t) => Task.fromMap(t, t['id'])).toList(),
        );
        await docRef.set(newRoutine.toMap());
      }

      for (var tMap in importedTasks) {
        final task = Task.fromMap(tMap, tMap['id']);
        if (task.alarmEnabled) {
          await LocalNotificationService.scheduleTaskNotifications(task);
        }
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('weekly_imported_$todayDocId', true);

      await _checkWeeklyTasksForToday();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Weekly tasks imported to Today\'s Tasks!'.tr()),
          ),
        );
      }
    } catch (e) {
      debugPrint("Error importing weekly tasks: $e");
    }
  }

  Future<void> _checkDailyTasksForToday() async {
    if (user == null) return;
    try {
      final todayDocId = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final prefs = await SharedPreferences.getInstance();
      final isAlreadyImported =
          prefs.getBool('daily_imported_$todayDocId') ?? false;
      if (isAlreadyImported) {
        if (mounted) {
          setState(() {
            _hasDailyTasksForToday = false;
            _todayDailyScheduledTasks = [];
          });
        }
        return;
      }

      final docRef = FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('dailyRoutines')
          .doc(todayDocId);

      final snapshot = await docRef.get();
      if (snapshot.exists && snapshot.data() != null) {
        final routine = DailyRoutine.fromMap(snapshot.data()!, snapshot.id);
        if (routine.tasks.isNotEmpty) {
          if (mounted) {
            setState(() {
              _hasDailyTasksForToday = true;
              _todayDailyScheduledTasks = routine.tasks;
            });
          }
          return;
        }
      }

      // If document doesn't exist or has no tasks, we mark as imported
      await prefs.setBool('daily_imported_$todayDocId', true);
      if (mounted) {
        setState(() {
          _hasDailyTasksForToday = false;
          _todayDailyScheduledTasks = [];
        });
      }
    } catch (e) {
      debugPrint("Error checking daily tasks: $e");
    }
  }

  Future<void> _importDailyScheduledTasks() async {
    if (user == null || _todayDailyScheduledTasks.isEmpty) return;

    try {
      final todayDocId = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('daily_imported_$todayDocId', true);

      // Trigger alarms/notifications for the imported daily tasks
      for (var task in _todayDailyScheduledTasks) {
        if (task.alarmEnabled) {
          await LocalNotificationService.scheduleTaskNotifications(task);
        }
      }

      setState(() {
        _hasDailyTasksForToday = false;
        _todayDailyScheduledTasks = [];
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Scheduled tasks activated for today!'.tr()),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      debugPrint("Error importing daily scheduled tasks: $e");
    }
  }

  Future<void> _dismissDailyScheduledTasks() async {
    if (user == null) return;

    // Show confirmation dialog before deleting tasks
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Scheduled Tasks?'.tr()),
        content: Text(
          'These tasks were set for today from the previous day. Do you want to delete them without adding to your task list?'
              .tr(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('No'.tr()),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: Text(
              'Yes'.tr(),
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final todayDocId = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('daily_imported_$todayDocId', true);

      final docRef = FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('dailyRoutines')
          .doc(todayDocId);

      await docRef.delete();

      setState(() {
        _hasDailyTasksForToday = false;
        _todayDailyScheduledTasks = [];
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Scheduled tasks dismissed and deleted.'.tr()),
          ),
        );
      }
    } catch (e) {
      debugPrint("Error dismissing daily scheduled tasks: $e");
    }
  }

  Widget _buildDailyTasksAlertCard() {
    if (!_hasDailyTasksForToday || _todayDailyScheduledTasks.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF6B21A8), const Color(0xFF0F172A)]
              : [const Color(0xFFF5F3FF), const Color(0xFFEDE9FE)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: const Color(0xFF8B5CF6).withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF8B5CF6).withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.bookmark_added_rounded,
                  color: Color(0xFF8B5CF6),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Today's Scheduled Tasks".tr(),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: isDark ? Colors.white : const Color(0xFF4C1D95),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "${_todayDailyScheduledTasks.length} tasks planned for today"
                          .tr(),
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF4C1D95).withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ..._todayDailyScheduledTasks.take(3).map((t) {
            final timeStr = t.startTime != null && t.endTime != null
                ? '${DateFormat.jm().format(t.startTime!)} - ${DateFormat.jm().format(t.endTime!)}'
                : 'No time set';
            return Padding(
              padding: const EdgeInsets.only(bottom: 8.0, left: 44.0),
              child: Row(
                children: [
                  const Icon(Icons.circle, size: 6, color: Color(0xFF8B5CF6)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t.title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.9)
                            : const Color(0xFF4C1D95),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    timeStr,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            );
          }),
          if (_todayDailyScheduledTasks.length > 3)
            Padding(
              padding: const EdgeInsets.only(left: 44.0, bottom: 8.0),
              child: Text(
                "+ ${_todayDailyScheduledTasks.length - 3} more tasks...".tr(),
                style: const TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: Colors.grey,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _dismissDailyScheduledTasks,
                child: Text(
                  'Dismiss'.tr(),
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _importDailyScheduledTasks,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF8B5CF6),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                ),
                child: Text('Add to Today\'s Tasks'.tr()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklyTasksAlertCard() {
    if (!_hasWeeklyTasksForToday || _todayWeeklyTasks.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E3A8A), const Color(0xFF0F172A)]
              : [const Color(0xFFEFF6FF), const Color(0xFFDBEAFE)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: const Color(0xFF3B82F6).withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.calendar_view_week_rounded,
                  color: Color(0xFF3B82F6),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Today's Weekly Routine".tr(),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: isDark ? Colors.white : const Color(0xFF1E3A8A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "${_todayWeeklyTasks.length} tasks scheduled for today"
                          .tr(),
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF1E3A8A).withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ..._todayWeeklyTasks.take(3).map((t) {
            final timeStr = t.startTime != null && t.endTime != null
                ? '${DateFormat.jm().format(t.startTime!)} - ${DateFormat.jm().format(t.endTime!)}'
                : 'No time set';
            return Padding(
              padding: const EdgeInsets.only(bottom: 8.0, left: 44.0),
              child: Row(
                children: [
                  const Icon(Icons.circle, size: 6, color: Color(0xFF3B82F6)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t.title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.9)
                            : const Color(0xFF1E3A8A),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    timeStr,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            );
          }),
          if (_todayWeeklyTasks.length > 3)
            Padding(
              padding: const EdgeInsets.only(left: 44.0, bottom: 8.0),
              child: Text(
                "+ ${_todayWeeklyTasks.length - 3} more tasks...".tr(),
                style: const TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: Colors.grey,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () async {
                  final prefs = await SharedPreferences.getInstance();
                  final todayDocId = DateFormat(
                    'yyyy-MM-dd',
                  ).format(DateTime.now());
                  await prefs.setBool('weekly_imported_$todayDocId', true);
                  setState(() {
                    _hasWeeklyTasksForToday = false;
                  });
                },
                child: Text(
                  'Dismiss'.tr(),
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _importWeeklyTasks,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF3B82F6),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                ),
                child: Text('Add to Today\'s Tasks'.tr()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (user != null) {
      _listenToTodaysRoutine();
      _loadStreak();
      _checkMissedTasksFromYesterday();
      _checkAndScheduleBreathingPopup();
      _startTaskAlertsTimer();
      _updateUserStatus(true); // Initial status update
      _checkWeeklyTasksForToday();
      _checkDailyTasksForToday();
      _loadReviewDue();
      _loadHabits(syncWeek: true);

      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) {
          UpdateService.checkUpdate(context);
        }
      });

      // রাতের সারাংশের "কালকের রুটিন" বাটন থেকে অ্যাপ খুললে
      LocalNotificationService.pendingAction.addListener(_onPendingNotificationAction);
      WidgetsBinding.instance.addPostFrameCallback((_) => _onPendingNotificationAction());
    }
  }

  Timer? _summaryDebounce;

  // ---------- দৈনিক লক্ষ্য ও streak-এর ছুটি ----------
  int _dailyGoal = 240;
  int _pomodoroMinutesToday = 0;
  bool _goalCelebrated = false;

  int get _todayStudyMinutes {
    var s = 0;
    for (final t in _currentRoutine?.tasks ?? const <Task>[]) {
      s += StudyHabitsService.taskSeconds(t.toMap());
    }
    return s ~/ 60 + _pomodoroMinutesToday;
  }

  Future<void> _loadHabits({bool syncWeek = false}) async {
    try {
      final goal = await StudyHabitsService.getDailyGoal();
      // Pomodoro-র মিনিট = আজকের মোট − টাস্কের মিনিট
      final total = await StudyHabitsService.studyMinutesOn(DateTime.now());
      var taskMin = 0;
      for (final t in _currentRoutine?.tasks ?? const <Task>[]) {
        taskMin += StudyHabitsService.taskSeconds(t.toMap());
      }
      taskMin ~/= 60;
      if (!mounted) return;
      setState(() {
        _dailyGoal = goal;
        _pomodoroMinutesToday = (total - taskMin).clamp(0, 24 * 60);
      });
      if (syncWeek) StudyHabitsService.scheduleWeeklyReport(); // এতে সাপ্তাহিক মিনিটও হালনাগাদ হয়
      _afterStudyChange();
    } catch (_) {}
  }

  Future<void> _afterStudyChange() async {
    final minutes = _todayStudyMinutes;
    StudyHabitsService.refreshReminder(minutes);
    if (await StudyHabitsService.maybeAwardGoalXp(minutes) && mounted && !_goalCelebrated) {
      _goalCelebrated = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(trx('🎯 Daily goal reached! +${StudyHabitsService.goalXp} XP', '🎯 আজকের লক্ষ্য পূরণ! +${StudyHabitsService.goalXp} XP')),
      ));
    }
  }

  String _hm(int minutes) {
    final h = minutes ~/ 60, m = minutes % 60;
    return trx('${h > 0 ? '${h}h ' : ''}${m}m', '${h > 0 ? '$h ঘ ' : ''}$m মি');
  }

  Widget _buildDailyGoalCard() {
    final scheme = Theme.of(context).colorScheme;
    final done = _todayStudyMinutes;
    final p = _dailyGoal == 0 ? 0.0 : (done / _dailyGoal).clamp(0.0, 1.0);
    final reached = done >= _dailyGoal;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _showGoalSheet,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  height: 64,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CircularProgressIndicator(
                        value: p,
                        strokeWidth: 7,
                        backgroundColor: scheme.primary.withValues(alpha: 0.12),
                        color: reached ? Colors.green : scheme.primary,
                        strokeCap: StrokeCap.round,
                      ),
                      Text('${(p * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trx('Daily goal', 'আজকের লক্ষ্য'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      const SizedBox(height: 2),
                      Text('${_hm(done)} / ${_hm(_dailyGoal)}',
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 2),
                      Text(
                        reached
                            ? trx('Goal reached 🎉 +${StudyHabitsService.goalXp} XP', 'লক্ষ্য পূরণ 🎉 +${StudyHabitsService.goalXp} XP')
                            : trx('${_hm(_dailyGoal - done)} to go', 'আর ${_hm(_dailyGoal - done)} বাকি'),
                        style: TextStyle(fontSize: 12, color: reached ? Colors.green : scheme.primary, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.tune_rounded, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showGoalSheet() async {
    int goal = _dailyGoal;
    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(trx('How long will you study each day?', 'প্রতিদিন কতক্ষণ পড়বেন?'),
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              Text(_hm(goal), style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Theme.of(ctx).colorScheme.primary)),
              Slider(
                value: goal.toDouble(),
                min: 30,
                max: 720,
                divisions: 23,
                label: _hm(goal),
                onChanged: (v) => setSheet(() => goal = v.round()),
              ),
              Text(
                trx('Task timers and Pomodoro sessions count. Reach it for +${StudyHabitsService.goalXp} XP.',
                    'টাস্কের টাইমার আর Pomodoro দুটোই গোনা হয়। পূরণ হলে +${StudyHabitsService.goalXp} XP।'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  await StudyHabitsService.setDailyGoal(goal);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
                child: Text('Save'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
    _loadHabits();
  }

  Future<void> _showStreakSheet() async {
    final left = await StudyHabitsService.freezesLeftThisMonth();
    final frozenToday = await StudyHabitsService.isFrozen(DateTime.now());
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.local_fire_department_rounded, color: Colors.orange, size: 48),
            Text(trx('$_currentStreak day streak', '$_currentStreak দিনের streak'),
                style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(
              trx('Sick or travelling? Take a day off — your streak won\'t break. You get $left more this month (max ${StudyHabitsService.freezesPerMonth}).',
                  'অসুস্থ বা ভ্রমণে? একদিন ছুটি নিন, streak ভাঙবে না। এই মাসে আর $leftটি ছুটি বাকি (মাসে সর্বোচ্চ ${StudyHabitsService.freezesPerMonth}টি)।'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: (left <= 0 || frozenToday)
                  ? null
                  : () async {
                      final ok = await StudyHabitsService.freezeToday();
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(ok
                            ? trx('Today is a day off. Your streak is safe ✓', 'আজ ছুটি নেওয়া হলো। আপনার streak নিরাপদ ✓')
                            : trx('No days off left this month.', 'এই মাসের ছুটি শেষ।')),
                      ));
                      _loadStreak();
                    },
              icon: const Icon(Icons.beach_access_rounded),
              label: Text(frozenToday ? trx('Today is already a day off', 'আজ ছুটি নেওয়া আছে') : trx('Take today off', 'আজ ছুটি নিন')),
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
            ),
            const SizedBox(height: 8),
            Text(
              trx('If you haven\'t studied by 9 PM, we\'ll remind you.', 'রাত ৯টার মধ্যে না পড়লে অ্যাপ মনে করিয়ে দেবে।'),
              style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  // আজকের রিভিশন (ফ্ল্যাশকার্ড + ভুলের খাতা) কতগুলো বাকি
  int _reviewDue = 0;

  Future<void> _loadReviewDue() async {
    try {
      final r = await DailyReviewService.load();
      if (mounted) setState(() => _reviewDue = r.total);
    } catch (_) {}
  }

  Widget _buildReviewDueCard() {
    if (_reviewDue <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: const Color(0xFF8B5CF6).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const DailyReviewScreen()),
          ).then((_) => _loadReviewDue()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const Icon(Icons.psychology_rounded, color: Color(0xFF8B5CF6)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    trx("Today's revision: $_reviewDue items", 'আজকের রিভিশন: $_reviewDueটি বাকি'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scheduleSummaryRefresh() {
    _summaryDebounce?.cancel();
    _summaryDebounce = Timer(const Duration(seconds: 3), () {
      NightlySummaryService.refresh();
      HomeWidgetService.refresh();
      _afterStudyChange();
    });
  }

  void _onPendingNotificationAction() {
    final action = LocalNotificationService.pendingAction.value;
    if (action == null || !mounted) return;
    LocalNotificationService.pendingAction.value = null;
    if (action == TaskNotificationActions.actionPlanTomorrow) {
      showNextDayRoutineSheet(context);
    } else if (action.startsWith('open:bot') ||
        action.startsWith('${TaskNotificationActions.actionPostpone15}|') ||
        action.startsWith('${TaskNotificationActions.actionTomorrow}|')) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => BotChatScreen(initialAction: action)));
    } else if (action == StudyHabitsService.openWeeklyReport) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const WeeklyReportScreen()));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (user == null) return;
    if (state == AppLifecycleState.resumed) {
      _updateUserStatus(true);
      _loadReviewDue();
      _loadHabits(syncWeek: true);
      LocalNotificationService.clearPastPrayerNotifications();
    } else {
      _updateUserStatus(false);
    }
  }

  Future<void> _updateUserStatus(bool isOnline) async {
    try {
      await FirebaseFirestore.instance.collection('users').doc(user!.uid).set({
        'lastSeen': FieldValue.serverTimestamp(),
        'appActive': isOnline,
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint("Error updating user status in Firestore: $e");
    }
  }

  void _listenToTodaysRoutine() {
    _routineSubscription?.cancel();
    _routineSubscription = _fetchCombinedRoutine().listen(
      (data) {
        if (mounted) {
          setState(() {
            _currentRoutine = data.localRoutine;
            _partnerTasks = data.partnerTasks;

            final List<Task> allTasks = [];
            if (data.localRoutine != null) {
              allTasks.addAll(data.localRoutine!.tasks);
            }
            allTasks.addAll(data.partnerTasks);
            _currentTasks = allTasks;

            _isLoadingRoutine = false;
          });
          _scheduleSummaryRefresh();
        }
      },
      onError: (err) {
        debugPrint("Error listening to combined routine: $err");
        if (mounted) {
          setState(() {
            _isLoadingRoutine = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Error loading tasks: $err".tr()),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _breathingTimer?.cancel();
    _missedTasksSnoozeTimer?.cancel();
    _taskAlertsTimer?.cancel();
    _routineSubscription?.cancel();
    _summaryDebounce?.cancel();
    LocalNotificationService.pendingAction.removeListener(_onPendingNotificationAction);
    super.dispose();
  }

  Timer? _taskAlertsTimer;
  final Set<String> _triggeredStartAlerts = {};
  final Set<String> _triggeredEndAlerts = {};
  List<Task> _currentTasks = [];

  int _heartbeatCounter = 0;

  void _startTaskAlertsTimer() {
    _taskAlertsTimer?.cancel();
    _taskAlertsTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
      if (user == null) return;
      _checkTaskTimes();
      _heartbeatCounter++;
      if (_heartbeatCounter >= 4) {
        _heartbeatCounter = 0;
        _updateUserStatus(true);
      }
    });
  }

  void _checkTaskTimes() {
    if (!mounted) return;
    final now = DateTime.now();
    debugPrint(
      '[TaskAlerts] Timer ticked. Current task count: ${_currentTasks.length}',
    );

    if (_currentTasks.isEmpty) {
      debugPrint('[TaskAlerts] No tasks in _currentTasks yet.');
      return;
    }

    for (var task in _currentTasks) {
      debugPrint(
        '[TaskAlerts] Task: "${task.title}", Status: "${task.status}", alarmEnabled: ${task.alarmEnabled}, isCompleted: ${task.isCompleted}, startTime: ${task.startTime}, endTime: ${task.endTime}',
      );
      if (!task.alarmEnabled) continue;

      // 1. Check Start Time
      if (task.startTime != null) {
        final diff = now.difference(task.startTime!);
        final isAfterStart = now.isAfter(task.startTime!);
        final isBeforeEnd = task.endTime == null || now.isBefore(task.endTime!);
        debugPrint(
          '[TaskAlerts] Start check for "${task.title}": isAfterStart=$isAfterStart, isBeforeEnd=$isBeforeEnd, diffInMinutes=${diff.inMinutes}, status=${task.status}',
        );

        if (task.status == 'pending' &&
            !task.isCompleted &&
            isAfterStart &&
            isBeforeEnd &&
            diff.inMinutes < 15) {
          final alertKey = '${task.id}_start';
          if (!_triggeredStartAlerts.contains(alertKey)) {
            _triggeredStartAlerts.add(alertKey);
            debugPrint(
              '[TaskAlerts] Triggering start dialog for task "${task.title}"',
            );
            _showInAppTaskStartDialog(task);
          }
        }
      }

      // 2. Check End Time
      if (task.endTime != null) {
        final diff = now.difference(task.endTime!);
        final isAfterEnd = now.isAfter(task.endTime!);
        debugPrint(
          '[TaskAlerts] End check for "${task.title}": isAfterEnd=$isAfterEnd, diffInMinutes=${diff.inMinutes}, status=${task.status}',
        );

        if (task.status == 'running' && isAfterEnd && diff.inMinutes < 15) {
          final alertKey = '${task.id}_end';
          if (!_triggeredEndAlerts.contains(alertKey)) {
            _triggeredEndAlerts.add(alertKey);
            debugPrint(
              '[TaskAlerts] Triggering end dialog for task "${task.title}"',
            );
            _showInAppTaskEndDialog(task);
          }
        }
      }
    }
  }

  void _showInAppTaskStartDialog(Task task) {
    SoundPlayer.playPushNotificationSound();
    final String timeRange =
        '${task.startTime != null ? DateFormat('h:mm a').format(task.startTime!) : 'N/A'} - ${task.endTime != null ? DateFormat('h:mm a').format(task.endTime!) : 'N/A'}';
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              Icon(
                Icons.alarm_on_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: 28,
              ),
              const SizedBox(width: 8),
              const Text(
                'টাস্ক শুরুর সময়!',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'আপনার নির্ধারিত কাজ "${task.title}" শুরু করার সময় হয়েছে।',
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'নির্ধারিত সময়: $timeRange',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(trx('Do you want to start it now?', 'আপনি কি এটি এখন শুরু করতে চান?'),
                style: TextStyle(fontSize: 14),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(trx('Not now', 'এখন না'),
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _updateTaskInFirestore(task.copyWith(status: 'running'));
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(trx('Yes, start', 'হ্যাঁ, শুরু করুন'),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _showInAppTaskEndDialog(Task task) {
    SoundPlayer.playPushNotificationSound();
    final String timeRange =
        '${task.startTime != null ? DateFormat('h:mm a').format(task.startTime!) : 'N/A'} - ${task.endTime != null ? DateFormat('h:mm a').format(task.endTime!) : 'N/A'}';
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.timer_off_rounded,
                color: Colors.redAccent,
                size: 28,
              ),
              const SizedBox(width: 8),
              const Text(
                'টাস্কের সময় শেষ!',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'আপনার কাজ "${task.title}" এর নির্ধারিত সময় শেষ হয়েছে।',
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 16,
                    color: Colors.redAccent,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'নির্ধারিত সময়: $timeRange',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.redAccent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(trx('Do you want to mark it as done?', 'আপনি কি এটি সম্পন্ন হিসেবে মার্ক করতে চান?'),
                style: TextStyle(fontSize: 14),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(trx('Later', 'পরে করব'),
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _updateTaskInFirestore(
                  task.copyWith(
                    status: 'completed',
                    isCompleted: true,
                    completedDurationMinutes: task.totalDurationMinutes,
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(trx('Done', 'সম্পন্ন'),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _checkMissedTasksFromYesterday() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    final shownKey = 'shown_missed_tasks_v2_$todayStr';
    final snoozeKey = 'snooze_yesterday_missed_$todayStr';

    if (prefs.getBool(shownKey) == true) return;

    // Check base time (11:10 AM)
    final targetTime = DateTime(now.year, now.month, now.day, 11, 10);
    if (now.isBefore(targetTime)) {
      _missedTasksSnoozeTimer?.cancel();
      _missedTasksSnoozeTimer = Timer(
        targetTime.difference(now),
        _checkMissedTasksFromYesterday,
      );
      return;
    }

    // Check if snoozed
    final snoozeTimeStr = prefs.getString(snoozeKey);
    if (snoozeTimeStr != null) {
      final snoozeTime = DateTime.parse(snoozeTimeStr);
      if (now.isBefore(snoozeTime)) {
        _missedTasksSnoozeTimer?.cancel();
        _missedTasksSnoozeTimer = Timer(
          snoozeTime.difference(now),
          _checkMissedTasksFromYesterday,
        );
        return;
      }
    }

    if (user == null) return;

    final yesterday = now.subtract(const Duration(days: 1));
    final yesterdayDocId = DateFormat('yyyy-MM-dd').format(yesterday);

    try {
      final docSnapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('dailyRoutines')
          .doc(yesterdayDocId)
          .get();

      if (!docSnapshot.exists || docSnapshot.data() == null) return;

      final routine = DailyRoutine.fromMap(docSnapshot.data()!, docSnapshot.id);
      final missedTasks = routine.tasks
          .where((t) => !t.isCompleted && t.status != 'completed')
          .toList();

      if (missedTasks.isNotEmpty && mounted) {
        await prefs.setBool(shownKey, true);

        Future.delayed(const Duration(seconds: 2), () {
          if (!mounted) return;
          showDialog(
            context: context,
            builder: (context) {
              return AlertDialog(
                title: Text("Yesterday's Missed Tasks".tr()),
                content: SizedBox(
                  width: double.maxFinite,
                  height: 250,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'You have some missed tasks from yesterday:'.tr(),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: ListView.builder(
                          itemCount: missedTasks.length,
                          itemBuilder: (ctx, i) {
                            return ListTile(
                              leading: const Icon(
                                Icons.circle,
                                size: 10,
                                color: Colors.red,
                              ),
                              title: Text(missedTasks[i].title),
                              subtitle: Text(
                                '${missedTasks[i].startTime != null ? DateFormat.jm().format(missedTasks[i].startTime!) : "N/A"} - ${missedTasks[i].endTime != null ? DateFormat.jm().format(missedTasks[i].endTime!) : "N/A"}',
                              ),
                              contentPadding: EdgeInsets.zero,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () async {
                      Navigator.of(context).pop();
                      final TimeOfDay? picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.now(),
                      );
                      if (picked != null) {
                        final snoozeTime = DateTime(
                          now.year,
                          now.month,
                          now.day,
                          picked.hour,
                          picked.minute,
                        );
                        if (snoozeTime.isAfter(DateTime.now())) {
                          await prefs.setString(
                            snoozeKey,
                            snoozeTime.toIso8601String(),
                          );
                          await prefs.remove(shownKey);
                          _checkMissedTasksFromYesterday();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${'Reminder set for'.tr()} ${picked.format(context)}',
                                ),
                              ),
                            );
                          }
                        }
                      } else {
                        // User cancelled time picker, so mark as shown anyway or maybe ask again
                        await prefs.setBool(shownKey, true);
                      }
                    },
                    child: Text('Remind me later'.tr()),
                  ),
                  TextButton(
                    onPressed: () {
                      prefs.setBool(shownKey, true);
                      Navigator.of(context).pop();
                    },
                    child: Text('OK'.tr()),
                  ),
                ],
              );
            },
          );
        });
      }
    } catch (e) {
      debugPrint("Error fetching yesterday's missed tasks: $e");
    }
  }

  Future<void> _checkAndScheduleBreathingPopup() async {
    final prefs = await SharedPreferences.getInstance();
    final lastTimeStr = prefs.getString('last_breathing_time');
    DateTime? lastTime;
    if (lastTimeStr != null) {
      lastTime = DateTime.tryParse(lastTimeStr);
    }

    final now = DateTime.now();

    // Check if 4 hours have passed since the last popup
    if (lastTime == null || now.difference(lastTime).inHours >= 4) {
      Future.delayed(const Duration(seconds: 3), () {
        _showBreathingPopup(isFromTimer: false);
      });
    } else {
      final remaining = const Duration(hours: 4) - now.difference(lastTime);
      _breathingTimer = Timer(remaining, () {
        _showBreathingPopup(isFromTimer: true);
      });
    }
  }

  void _showBreathingPopup({bool isFromTimer = false}) async {
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'last_breathing_time',
      DateTime.now().toIso8601String(),
    );

    final String title = isFromTimer
        ? 'Take a Short Break'.tr()
        : 'Stay Focused'.tr();
    final String content = isFromTimer
        ? 'You have been working for almost 4 hours. A short breathing exercise will help boost your concentration.'
              .tr()
        : 'Let us take a short breathing exercise to improve focus and relieve fatigue!'
              .tr();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: Text('Not Now'.tr()),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const BreathingPlayerScreen(
                      title: 'Box Breathing',
                      phases: [4, 4, 4, 4],
                    ),
                  ),
                );
              },
              child: Text('Do Exercise'.tr()),
            ),
          ],
        );
      },
    );

    _breathingTimer?.cancel();
    _breathingTimer = Timer.periodic(const Duration(hours: 4), (timer) {
      _showBreathingPopup(isFromTimer: true);
    });
  }

  Future<void> _loadStreak() async {
    try {
      final streak = await GamificationService.calculateStreak();
      // Leaderboard-এর জন্য streak প্রোফাইলে সেভ করা
      GamificationService.saveStreak(streak);
      HomeWidgetService.refresh(streak: streak); // হোম স্ক্রিন উইজেটে streak
      if (mounted) {
        setState(() {
          _currentStreak = streak;
        });
      }
    } catch (e) {
      debugPrint("Error loading streak on dashboard: $e");
    }
  }

  Stream<DailyRoutine?> _fetchTodaysRoutine() {
    if (user == null) {
      return Stream.value(null); // Return an empty stream if user is null
    }
    return FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('dailyRoutines')
        .doc(_todayDocId)
        .snapshots()
        .map((snapshot) {
          if (snapshot.exists && snapshot.data() != null) {
            return DailyRoutine.fromMap(snapshot.data()!, snapshot.id);
          }
          return null;
        });
  }

  Stream<DashboardRoutineData> _fetchCombinedRoutine() {
    if (user == null) {
      return Stream.value(DashboardRoutineData());
    }

    final controller = StreamController<DashboardRoutineData>.broadcast();

    StreamSubscription? localSubscription;
    StreamSubscription? roomsSubscription;
    Map<String, StreamSubscription> roomTasksSubscriptions = {};

    DailyRoutine? localRoutine;
    Map<String, List<Task>> partnerRoomTasks = {};

    void emitCombined() {
      if (controller.isClosed) return;

      List<Task> combinedTasks = [];
      partnerRoomTasks.forEach((roomCode, tasks) {
        combinedTasks.addAll(tasks);
      });

      controller.add(
        DashboardRoutineData(
          localRoutine: localRoutine,
          partnerTasks: combinedTasks,
        ),
      );
    }

    // 1. Listen to local daily routine
    localSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('dailyRoutines')
        .doc(_todayDocId)
        .snapshots()
        .listen(
          (snapshot) {
            if (snapshot.exists && snapshot.data() != null) {
              localRoutine = DailyRoutine.fromMap(
                snapshot.data()!,
                snapshot.id,
              );
            } else {
              localRoutine = null;
            }
            emitCombined();
          },
          onError: (err) {
            debugPrint("Error listening to local routine: $err");
            if (!controller.isClosed) {
              controller.addError(err);
            }
          },
        );

    // 2. Listen to partner rooms user is participant in
    roomsSubscription = FirebaseFirestore.instance
        .collection('partner_rooms')
        .where('participants', arrayContains: user!.uid)
        .snapshots()
        .listen(
          (roomsSnap) {
            final Map<String, String> roomCreatorMap = {};
            final List<String> activeRoomCodes = [];
            for (final doc in roomsSnap.docs) {
              final roomCode = doc.id;
              final data = doc.data();
              final creatorId = data['creatorId'] ?? '';
              roomCreatorMap[roomCode] = creatorId;
              activeRoomCodes.add(roomCode);
            }

            // Cancel subscriptions for rooms user is no longer in
            final keysToRemove = <String>[];
            roomTasksSubscriptions.forEach((roomCode, sub) {
              if (!activeRoomCodes.contains(roomCode)) {
                sub.cancel();
                keysToRemove.add(roomCode);
              }
            });
            for (final key in keysToRemove) {
              roomTasksSubscriptions.remove(key);
              partnerRoomTasks.remove(key);
            }

            // Add subscriptions for new rooms
            for (final roomCode in activeRoomCodes) {
              if (!roomTasksSubscriptions.containsKey(roomCode)) {
                final sub = FirebaseFirestore.instance
                    .collection('partner_rooms')
                    .doc(roomCode)
                    .collection('tasks')
                    .snapshots()
                    .listen(
                      (tasksSnap) {
                        final List<Task> tasksList = [];
                        final creatorId = roomCreatorMap[roomCode] ?? '';
                        final isAdmin = creatorId == user!.uid;

                        for (final doc in tasksSnap.docs) {
                          final tData = doc.data();
                          final completedUsers = List<String>.from(
                            tData['completedUsers'] ?? [],
                          );
                          final oldIsCompleted = tData['isCompleted'] ?? false;
                          final oldCompletedBy = tData['completedBy'];

                          final isCompletedByMe =
                              completedUsers.contains(user!.uid) ||
                              (oldIsCompleted && oldCompletedBy == user!.uid);

                          final baseTask = Task.fromMap(
                            tData,
                            'partner_${roomCode}_${isAdmin ? 'admin' : 'member'}_${doc.id}',
                          );
                          final resolvedStatus = isCompletedByMe
                              ? 'completed'
                              : (baseTask.status == 'completed'
                                    ? 'pending'
                                    : baseTask.status);

                          final taskWithoutSuffix = baseTask.copyWith(
                            isCompleted: isCompletedByMe,
                            status: resolvedStatus,
                          );
                          tasksList.add(taskWithoutSuffix);
                        }
                        partnerRoomTasks[roomCode] = tasksList;
                        emitCombined();
                      },
                      onError: (err) {
                        debugPrint(
                          "Error listening to partner room $roomCode tasks: $err",
                        );
                        if (!controller.isClosed) {
                          controller.addError(err);
                        }
                      },
                    );
                roomTasksSubscriptions[roomCode] = sub;
              }
            }
            emitCombined();
          },
          onError: (err) {
            debugPrint("Error listening to partner rooms list: $err");
            if (!controller.isClosed) {
              controller.addError(err);
            }
          },
        );

    controller.onCancel = () {
      localSubscription?.cancel();
      roomsSubscription?.cancel();
      roomTasksSubscriptions.forEach((_, sub) => sub.cancel());
    };

    return controller.stream;
  }

  Future<void> _addTaskToFirestore(Task newTask) async {
    if (user == null) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('daily_imported_$_todayDocId', true);
    if (mounted) {
      setState(() {
        _hasDailyTasksForToday = false;
        _todayDailyScheduledTasks = [];
      });
    }

    final docRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('dailyRoutines')
        .doc(_todayDocId);

    final snapshot = await docRef.get();
    if (snapshot.exists) {
      await docRef.update({
        'tasks': FieldValue.arrayUnion([newTask.toMap()]),
      });
    } else {
      final newRoutine = DailyRoutine(
        id: _todayDocId,
        userId: user!.uid,
        date: DateTime.now(),
        tasks: [newTask],
      );
      await docRef.set(newRoutine.toMap());
    }

    if (newTask.alarmEnabled) {
      await LocalNotificationService.scheduleTaskNotifications(newTask);
    }

    // Auto-schedule 1-4-7 revision reminders for the new task
    await LocalNotificationService.scheduleRevisionNotifications(
      taskTitle: newTask.title,
      taskSubject: newTask.subject ?? newTask.title,
      taskDate: DateTime.now(),
    );

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Task Added Successfully!'.tr())));
    }
  }

  void _openFullTaskForm() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true, // কিবোর্ড উঠলে ফর্ম স্ক্রল করার জন্য
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => AddTaskBottomSheet(
        title: 'Add New Task'.tr(),
        submitButtonText: 'Save'.tr(),
        onTaskAdded: (newTask) {
          _addTaskToFirestore(newTask);
        },
      ),
    );
  }

  void _openQuickAdd() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => QuickAddTaskSheet(
        onTaskAdded: _addQuickTask,
        onOpenFullForm: _openFullTaskForm,
      ),
    );
  }

  /// আজকের টাস্ক আজকের রুটিনে; "কাল/পরশু" বললে সেই দিনের রুটিনে
  Future<void> _addQuickTask(Task task) async {
    final start = task.startTime ?? DateTime.now();
    final now = DateTime.now();
    final isToday = start.year == now.year && start.month == now.month && start.day == now.day;
    if (isToday || user == null) {
      await _addTaskToFirestore(task);
      return;
    }
    final docId = DateFormat('yyyy-MM-dd').format(start);
    final docRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('dailyRoutines')
        .doc(docId);
    final snap = await docRef.get();
    if (snap.exists) {
      await docRef.update({
        'tasks': FieldValue.arrayUnion([task.toMap()]),
      });
    } else {
      await docRef.set(DailyRoutine(id: docId, userId: user!.uid, date: start, tasks: [task]).toMap());
    }
    if (task.alarmEnabled) {
      await LocalNotificationService.scheduleTaskNotifications(task);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(trx('Added to ${DateFormat('d MMM').format(start)}\'s routine ✓', '${DateFormat('d MMM').format(start)} তারিখের রুটিনে যোগ হয়েছে ✓')),
      ));
    }
  }

  Future<void> _addTasksToFirestore(List<Task> newTasks) async {
    if (user == null || newTasks.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('daily_imported_$_todayDocId', true);
    if (mounted) {
      setState(() {
        _hasDailyTasksForToday = false;
        _todayDailyScheduledTasks = [];
      });
    }

    final docRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('dailyRoutines')
        .doc(_todayDocId);

    final snapshot = await docRef.get();
    if (snapshot.exists) {
      await docRef.update({
        'tasks': FieldValue.arrayUnion(newTasks.map((t) => t.toMap()).toList()),
      });
    } else {
      final newRoutine = DailyRoutine(
        id: _todayDocId,
        userId: user!.uid,
        date: DateTime.now(),
        tasks: newTasks,
      );
      await docRef.set(newRoutine.toMap());
    }

    for (var t in newTasks) {
      if (t.alarmEnabled) {
        await LocalNotificationService.scheduleTaskNotifications(t);
      }
      // Auto-schedule 1-4-7 revision reminders for each AI-added task
      await LocalNotificationService.scheduleRevisionNotifications(
        taskTitle: t.title,
        taskSubject: t.subject ?? t.title,
        taskDate: DateTime.now(),
      );
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('AI Routine Added Successfully!'.tr())),
      );
    }
  }

  Future<void> _updateTaskInFirestore(Task updatedTask) async {
    if (user == null) return;
    if (updatedTask.status != 'pending' || updatedTask.isCompleted) {
      // শুরু/শেষ হয়ে গেছে: বটের "এখনো শুরু হয়নি" নোটিফিকেশন আর লাগবে না
      LocalNotificationService.cancelTaskCheckIn(updatedTask.id);
    }

    if (updatedTask.id.startsWith('partner_')) {
      final parts = updatedTask.id.split('_');
      if (parts.length >= 4) {
        final roomCode = parts[1];
        final docId = parts.sublist(3).join('_');

        final docRef = FirebaseFirestore.instance
            .collection('partner_rooms')
            .doc(roomCode)
            .collection('tasks')
            .doc(docId);

        final docSnap = await docRef.get();
        if (docSnap.exists) {
          final data = docSnap.data() as Map<String, dynamic>;
          List<String> completedUsers = List<String>.from(
            data['completedUsers'] ?? [],
          );

          final Map<String, dynamic> updateData = updatedTask.toMap();
          updateData['id'] = docId;

          String cleanTitle = updatedTask.title;
          final suffix = ' (${'P Task'.tr()})';
          if (cleanTitle.endsWith(suffix)) {
            cleanTitle = cleanTitle.substring(
              0,
              cleanTitle.length - suffix.length,
            );
          }
          updateData['title'] = cleanTitle;

          updateData['completedUsers'] = completedUsers;

          if (updatedTask.isCompleted || updatedTask.status == 'completed') {
            if (!completedUsers.contains(user!.uid)) {
              completedUsers.add(user!.uid);
            }
            updateData['completedUsers'] = completedUsers;
            updateData['isCompleted'] = false;
            updateData['status'] = 'completed';
            await _addPartnerTaskToLocalHistory(
              user!.uid,
              updatedTask,
              isCompleted: true,
            );
          } else {
            if (completedUsers.contains(user!.uid)) {
              completedUsers.remove(user!.uid);
            }
            updateData['completedUsers'] = completedUsers;
            updateData['isCompleted'] = false;
            updateData['status'] = updatedTask.status == 'completed'
                ? 'pending'
                : updatedTask.status;
            await _addPartnerTaskToLocalHistory(
              user!.uid,
              updatedTask,
              isCompleted: false,
            );
          }

          await docRef.update(updateData);
        }
      }
      return;
    }

    final String todayDocId = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final String newDocId = updatedTask.startTime != null
        ? DateFormat('yyyy-MM-dd').format(updatedTask.startTime!)
        : todayDocId;

    // Check today's document first
    final todayDocRef = FirebaseFirestore.instance
        .collection('users')
        .doc(user!.uid)
        .collection('dailyRoutines')
        .doc(todayDocId);

    final todaySnapshot = await todayDocRef.get();
    bool updatedInToday = false;

    final String cleanOldId = updatedTask.id.replaceFirst('resumed_', '');

    if (todaySnapshot.exists) {
      DailyRoutine routine = DailyRoutine.fromMap(
        todaySnapshot.data()!,
        todaySnapshot.id,
      );
      int index = routine.tasks.indexWhere(
        (t) => t.id == updatedTask.id || t.id == cleanOldId,
      );
      if (index != -1) {
        if (todayDocId == newDocId) {
          // Same day update in today's document
          routine.tasks[index] = updatedTask;
          await todayDocRef.update({
            'tasks': routine.tasks.map((t) => t.toMap()).toList(),
          });
        } else {
          // Moved from today to another day (e.g. tomorrow)
          routine.tasks.removeAt(index);
          await todayDocRef.update({
            'tasks': routine.tasks.map((t) => t.toMap()).toList(),
          });

          // Add to new day
          final newDocRef = FirebaseFirestore.instance
              .collection('users')
              .doc(user!.uid)
              .collection('dailyRoutines')
              .doc(newDocId);
          final newSnapshot = await newDocRef.get();
          if (newSnapshot.exists) {
            DailyRoutine newRoutine = DailyRoutine.fromMap(
              newSnapshot.data()!,
              newSnapshot.id,
            );
            newRoutine.tasks.removeWhere(
              (t) => t.id == updatedTask.id || t.id == cleanOldId,
            );
            newRoutine.tasks.add(updatedTask);
            await newDocRef.update({
              'tasks': newRoutine.tasks.map((t) => t.toMap()).toList(),
            });
          } else {
            final newRoutine = DailyRoutine(
              id: newDocId,
              userId: user!.uid,
              date: DateFormat('yyyy-MM-dd').parse(newDocId),
              tasks: [updatedTask],
            );
            await newDocRef.set(newRoutine.toMap());
          }
        }
        updatedInToday = true;
      }
    }

    if (!updatedInToday) {
      // It's not in today's routine. Check yesterday's routine!
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final yesterdayDocId = DateFormat('yyyy-MM-dd').format(yesterday);

      final yesterdayDocRef = FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('dailyRoutines')
          .doc(yesterdayDocId);

      final yesterdaySnapshot = await yesterdayDocRef.get();
      if (yesterdaySnapshot.exists) {
        DailyRoutine routine = DailyRoutine.fromMap(
          yesterdaySnapshot.data()!,
          yesterdaySnapshot.id,
        );
        int index = routine.tasks.indexWhere(
          (t) => t.id == updatedTask.id || t.id == cleanOldId,
        );
        if (index != -1) {
          if (yesterdayDocId == newDocId) {
            // Same day update in yesterday's document
            routine.tasks[index] = updatedTask;
            await yesterdayDocRef.update({
              'tasks': routine.tasks.map((t) => t.toMap()).toList(),
            });
          } else {
            // Moved from yesterday to today/tomorrow
            routine.tasks.removeAt(index);
            await yesterdayDocRef.update({
              'tasks': routine.tasks.map((t) => t.toMap()).toList(),
            });

            // Add to new day
            final newDocRef = FirebaseFirestore.instance
                .collection('users')
                .doc(user!.uid)
                .collection('dailyRoutines')
                .doc(newDocId);
            final newSnapshot = await newDocRef.get();
            if (newSnapshot.exists) {
              DailyRoutine newRoutine = DailyRoutine.fromMap(
                newSnapshot.data()!,
                newSnapshot.id,
              );
              newRoutine.tasks.removeWhere(
                (t) => t.id == updatedTask.id || t.id == cleanOldId,
              );
              newRoutine.tasks.add(updatedTask);
              await newDocRef.update({
                'tasks': newRoutine.tasks.map((t) => t.toMap()).toList(),
              });
            } else {
              final newRoutine = DailyRoutine(
                id: newDocId,
                userId: user!.uid,
                date: DateFormat('yyyy-MM-dd').parse(newDocId),
                tasks: [updatedTask],
              );
              await newDocRef.set(newRoutine.toMap());
            }
          }
        }
      }
    }

    // Schedule/cancel notifications
    if (updatedTask.alarmEnabled &&
        updatedTask.status != 'completed' &&
        !updatedTask.isCompleted) {
      await LocalNotificationService.scheduleTaskNotifications(updatedTask);
    } else {
      await LocalNotificationService.cancelTaskNotifications(updatedTask.id);
    }

    if (updatedTask.status == 'completed') {
      _loadStreak();
    }
  }

  Future<void> _addPartnerTaskToLocalHistory(
    String userId,
    Task task, {
    required bool isCompleted,
  }) async {
    final docRef = FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .collection('dailyRoutines')
        .doc(_todayDocId);

    final suffix = ' (${'P Task'.tr()})';
    String cleanTitle = task.title;
    if (cleanTitle.endsWith(suffix)) {
      cleanTitle = cleanTitle.substring(0, cleanTitle.length - suffix.length);
    }
    final historyTitle = '$cleanTitle$suffix';

    final localTask = task.copyWith(
      title: historyTitle,
      subject: task.subject != null ? '${task.subject}$suffix' : null,
      isCompleted: isCompleted,
      status: isCompleted ? 'completed' : 'pending',
    );

    final snapshot = await docRef.get();
    if (snapshot.exists) {
      final routine = DailyRoutine.fromMap(snapshot.data()!, snapshot.id);
      int index = routine.tasks.indexWhere((t) => t.id == localTask.id);
      if (index != -1) {
        routine.tasks[index] = localTask;
      } else {
        routine.tasks.add(localTask);
      }
      await docRef.update({
        'tasks': routine.tasks.map((t) => t.toMap()).toList(),
      });
    } else {
      final newRoutine = DailyRoutine(
        id: _todayDocId,
        userId: userId,
        date: DateTime.now(),
        tasks: [localTask],
      );
      await docRef.set(newRoutine.toMap());
    }
  }

  // সব মিসড টাস্ক দেখানোর বটম শিট
  void _showAllMissedTasks(List<Task> missedTasks) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          maxChildSize: 0.9,
          minChildSize: 0.5,
          builder: (_, controller) {
            return SafeArea(
              top: true,
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "All Missed Tasks".tr(),
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.error,
                          ),
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: ListView.builder(
                        controller: controller,
                        itemCount: missedTasks.length,
                        itemBuilder: (context, index) {
                          return ActiveTaskCard(
                            task: missedTasks[index],
                            onUpdate: _updateTaskInFirestore,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;

        final shouldExit = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Confirm'.tr()),
            content: Text('Are you sure you want to exit the app?'.tr()),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text('No'.tr()),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                child: Text(
                  'Yes'.tr(),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        );

        if (shouldExit == true) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        appBar: _bottomNavIndex == 0
            ? AppBar(
                backgroundColor: Theme.of(context).colorScheme.surface,
                elevation: 0,
                scrolledUnderElevation:
                    0, // স্ক্রল করার সময় ডিফল্ট শ্যাডো অফ রাখার জন্য
                centerTitle: true,
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.school_rounded,
                      color: Theme.of(context).colorScheme.primary,
                      size: 28,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'StudyMate',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).colorScheme.primary,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              )
            : null,
        body: _buildBodyContent(),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _bottomNavIndex,
          onDestinationSelected: (index) {
            setState(() {
              _bottomNavIndex = index;
            });
          },
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.home_rounded),
              label: 'Home'.tr(),
            ),
            NavigationDestination(
              icon: const Icon(Icons.build_circle_outlined),
              selectedIcon: const Icon(Icons.build_circle_rounded),
              label: 'Tools'.tr(),
            ),
            NavigationDestination(
              icon: const Icon(Icons.self_improvement_outlined),
              selectedIcon: const Icon(Icons.self_improvement_rounded),
              label: trx('Focus', 'মনোযোগ'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.person_outline),
              selectedIcon: const Icon(Icons.person_rounded),
              label: 'Profile'.tr(),
            ),
          ],
        ),
        floatingActionButton: _bottomNavIndex == 0
            ? GestureDetector(
                // লম্বা করে চাপলে এক লাইনের দ্রুত টাস্ক ফর্ম
                onLongPress: () {
                  HapticFeedback.mediumImpact();
                  _openQuickAdd();
                },
                child: FloatingActionButton.extended(
                onPressed: _openFullTaskForm,
                label: Text(
                  'New Task'.tr(),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onPrimary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                icon: Icon(
                  Icons.add,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                elevation: 8,
              ),
              )
            : null,
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      ),
    );
  }

  Widget _buildBodyContent() {
    if (_bottomNavIndex == 1) {
      return ToolsScreen(onTasksGenerated: _addTasksToFirestore);
    } else if (_bottomNavIndex == 2) {
      return const FocusHubScreen();
    } else if (_bottomNavIndex == 3) {
      return const ProfileScreen();
    }

    final now = DateTime.now();
    List<Task> activeTasks = [];
    List<Task> missedTasks = [];
    List<Task> otherTasks = [];
    List<Task> oldHistoryTasks = [];
    final activePartnerTasks = _partnerTasks
        .where((t) => t.status != 'completed' && !t.isCompleted)
        .toList();

    if (!_isLoadingRoutine &&
        _currentRoutine != null &&
        _currentRoutine!.tasks.isNotEmpty) {
      if (!_hasDailyTasksForToday) {
        for (var t in _currentRoutine!.tasks) {
          if (t.status == 'completed') continue;

          if (t.id.startsWith('resumed_')) {
            oldHistoryTasks.add(t);
            continue;
          }

          double progress = t.totalDurationMinutes > 0
              ? (t.elapsedSeconds / (t.totalDurationMinutes * 60))
              : 0.0;

          if (t.endTime != null && t.endTime!.isBefore(now) && progress < 0.1) {
            missedTasks.add(t);
          } else if (t.startTime == null || t.endTime == null) {
            otherTasks.add(t);
          } else {
            activeTasks.add(t);
          }
        }

        activeTasks.sort(
          (a, b) => (a.startTime ?? DateTime.now()).compareTo(
            b.startTime ?? DateTime.now(),
          ),
        );
        missedTasks.sort(
          (a, b) => (a.startTime ?? DateTime.now()).compareTo(
            b.startTime ?? DateTime.now(),
          ),
        );
        oldHistoryTasks.sort(
          (a, b) => (a.startTime ?? DateTime.now()).compareTo(
            b.startTime ?? DateTime.now(),
          ),
        );
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 80),
      child: TweenAnimationBuilder(
        tween: Tween<double>(begin: 0, end: 1),
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeOutQuad,
        builder: (context, double value, child) {
          return Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, 20 * (1 - value)),
              child: child,
            ),
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // User name, welcome and Message Icon (Moved from header to scrollable body)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.displayName ?? "User",
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                    ),
                    Row(
                      children: [
                        Text(
                          'Welcome back!'.tr(),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                        if (_currentStreak > 0) ...[
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: _showStreakSheet,
                            child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.orange.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.local_fire_department_rounded,
                                  color: Colors.orange,
                                  size: 14,
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  '$_currentStreak ${'Day Streak'.tr()}',
                                  style: const TextStyle(
                                    color: Colors.orange,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildNotificationIcon(context),
                    const SizedBox(width: 8),
                    _buildMessageIcon(context),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 24),
            InkWell(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const CalendarScreen()),
                );
              },
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            LanguageManager.formatDate(DateTime.now()),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                BengaliDateHelper.getBengaliDate(
                                  DateTime.now(),
                                ),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Colors.orange.shade700,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '•',
                                style: TextStyle(
                                  color: Colors.grey.shade500,
                                  fontSize: 10,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  IslamicService.getHijriDateBn(DateTime.now()),
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Colors.teal.shade700,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 14,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _buildSpecialIslamicDayBanner(context),
            _buildTodayProgressCard(context),
            _buildDailyGoalCard(),
            _buildWeeklyTasksAlertCard(),
            _buildDailyTasksAlertCard(),
            _buildReviewDueCard(),
            const SizedBox(height: 30),

            if (_isLoadingRoutine)
              const SkeletonCardList(count: 3, padding: EdgeInsets.zero, shrinkWrap: true, cardHeight: 120)
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Today's Tasks".tr(),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (activeTasks.isNotEmpty) ...[
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: activeTasks.length,
                      itemBuilder: (context, index) {
                        return ActiveTaskCard(
                          task: activeTasks[index],
                          onUpdate: _updateTaskInFirestore,
                          showCheckbox: false,
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (activeTasks.isEmpty &&
                      missedTasks.isEmpty &&
                      otherTasks.isEmpty) ...[
                    // ফাঁকা অবস্থায় কী করতে হবে তা দেখানো
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 20.0, top: 4.0),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "No tasks listed for today.".tr(),
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            trx('Type one line like "English grammar 8–10pm" and it is added.',
                                '"বাংলা ব্যাকরণ ৮টা–১০টা" এভাবে এক লাইন লিখলেই টাস্ক তৈরি হবে।'),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: _openQuickAdd,
                                icon: const Icon(Icons.bolt_rounded, size: 18),
                                label: Text(trx('Quick add', 'দ্রুত যোগ')),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => const WeeklyOverviewScreen()),
                                ),
                                icon: const Icon(Icons.calendar_view_week_rounded, size: 18),
                                label: Text(trx('Weekly routine', 'সাপ্তাহিক রুটিন')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (missedTasks.isNotEmpty) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "Missed Tasks".tr(),
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.error,
                              ),
                        ),
                        TextButton(
                          onPressed: () => _showAllMissedTasks(missedTasks),
                          child: Text(
                            "See all".tr(),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: missedTasks.take(4).length,
                      itemBuilder: (context, index) {
                        return ActiveTaskCard(
                          task: missedTasks[index],
                          onUpdate: _updateTaskInFirestore,
                          showCheckbox: false,
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                  ],

                  if (oldHistoryTasks.isNotEmpty) ...[
                    Text(
                      "Old History Tasks".tr(),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.purple.shade700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: oldHistoryTasks.length,
                      itemBuilder: (context, index) {
                        return ActiveTaskCard(
                          task: oldHistoryTasks[index],
                          onUpdate: _updateTaskInFirestore,
                          showCheckbox: true,
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                  ],

                  if (otherTasks.isNotEmpty) ...[
                    Text(
                      "Other Tasks".tr(),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: otherTasks.length,
                      itemBuilder: (context, index) {
                        return ActiveTaskCard(
                          task: otherTasks[index],
                          onUpdate: _updateTaskInFirestore,
                          showCheckbox: false,
                        );
                      },
                    ),
                  ],
                  // Partner Tasks Section
                  if (activePartnerTasks.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      "Partner Tasks".tr(),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: activePartnerTasks.length,
                      itemBuilder: (context, index) {
                        return ActiveTaskCard(
                          task: activePartnerTasks[index],
                          onUpdate: _updateTaskInFirestore,
                          showCheckbox: true,
                        );
                      },
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationIcon(BuildContext context) {
    if (user == null) {
      return IconButton(
        icon: Icon(
          Icons.notifications_outlined,
          color: Theme.of(context).colorScheme.onSurface,
          size: 30,
        ),
        onPressed: () {},
      );
    }

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user!.uid)
          .collection('notifications')
          .where('isRead', isEqualTo: false)
          .snapshots(),
      builder: (context, snapshot) {
        int totalUnread = 0;
        if (snapshot.hasData) {
          final now = DateTime.now();
          for (var doc in snapshot.data!.docs) {
            final data = doc.data() as Map<String, dynamic>;
            // Only count if it's not a future scheduled notification
            final Timestamp? scheduledTime =
                data['scheduledTime'] as Timestamp?;
            if (scheduledTime == null || !scheduledTime.toDate().isAfter(now)) {
              totalUnread++;
            }
          }
        }

        return Stack(
          children: [
            IconButton(
              icon: Icon(
                Icons.notifications_outlined,
                color: Theme.of(context).colorScheme.onSurface,
                size: 30,
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const NotificationsHubScreen(),
                  ),
                );
              },
            ),
            if (totalUnread > 0)
              Positioned(
                right: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    totalUnread > 9 ? '9+' : totalUnread.toString(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildMessageIcon(BuildContext context) {
    if (user == null) {
      return IconButton(
        icon: Icon(
          Icons.message_outlined,
          color: Theme.of(context).colorScheme.onSurface,
          size: 30,
        ),
        onPressed: () {},
      );
    }

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: user!.uid)
          .snapshots(),
      builder: (context, chatsSnap) {
        return StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('users')
              .doc(user!.uid)
              .collection('friends')
              .where('status', isEqualTo: 'pending')
              .snapshots(),
          builder: (context, requestsSnap) {
            int unreadMessages = 0;
            if (chatsSnap.hasData) {
              for (var doc in chatsSnap.data!.docs) {
                final data = doc.data() as Map<String, dynamic>;
                final Map<String, dynamic> unreadMap =
                    data['unreadCount'] ?? {};
                unreadMessages += (unreadMap[user!.uid] as num? ?? 0).toInt();
              }
            }

            int pendingRequests = 0;
            if (requestsSnap.hasData) {
              pendingRequests = requestsSnap.data!.docs.length;
            }

            int totalNotifications = unreadMessages + pendingRequests;

            return Stack(
              children: [
                IconButton(
                  icon: Icon(
                    Icons.message_outlined,
                    color: Theme.of(context).colorScheme.onSurface,
                    size: 30,
                  ),
                  onPressed: () {
                    if (unreadMessages > 0 && pendingRequests > 0) {
                      // Both are available, show choice dialog
                      showDialog(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text('Notifications'.tr()),
                          content: Text('Where would you like to go?'.tr()),
                          actions: [
                            TextButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const SocialHubScreen(
                                      initialTabIndex: 0,
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.chat_rounded),
                              label: Text(
                                '${'Messages'.tr()} ($unreadMessages)',
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const SocialHubScreen(
                                      initialTabIndex: 3,
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.people_rounded),
                              label: Text(
                                '${'Friend Requests'.tr()} ($pendingRequests)',
                              ),
                            ),
                          ],
                        ),
                      );
                    } else if (pendingRequests > 0) {
                      // Navigate to My Friends (tab 3)
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              const SocialHubScreen(initialTabIndex: 3),
                        ),
                      );
                    } else {
                      // Default to Chats (tab 0)
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              const SocialHubScreen(initialTabIndex: 0),
                        ),
                      );
                    }
                  },
                ),
                if (totalNotifications > 0)
                  Positioned(
                    right: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      child: Text(
                        '$totalNotifications',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTodayProgressCard(BuildContext context) {
    if (_isLoadingRoutine) {
      return const Center(child: CircularProgressIndicator());
    }

    final DailyRoutine? routine = _currentRoutine;

    if (routine == null || routine.tasks.isEmpty) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: Theme.of(
              context,
            ).colorScheme.primary.withValues(alpha: 0.15),
            width: 1.5,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.add_task_rounded,
                size: 40,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              "No tasks set for today".tr(),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              "Tap the 'New Task' button at the bottom of the screen to plan your study routine and stay productive!"
                  .tr(),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    // Routine exists, calculate progress
    double progress = routine.progress;
    int progressPercentage = (progress * 100).toInt();

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TodaysTasksScreen(dailyRoutine: routine),
          ),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Theme.of(context).colorScheme.primary,
              const Color(0xFF3B82F6),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.3),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "Today's Progress".tr(),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    '$progressPercentage%',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 12,
                  backgroundColor: Colors.white.withValues(alpha: 0.2),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpecialIslamicDayBanner(BuildContext context) {
    final specialDay = IslamicService.getSpecialIslamicDay(DateTime.now());
    if (specialDay == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF065F46), // Emerald 800
            Colors.teal.shade900,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF10B981).withValues(alpha: 0.15), // Emerald
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.brightness_3_rounded,
              color: Colors.amber,
              size: 28,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  specialDay['title']!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  specialDay['desc']!,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// Add Task Form (টাস্ক যুক্ত করার ফর্ম)
// ==========================================
class AddTaskBottomSheet extends StatefulWidget {
  final Function(Task) onTaskAdded;
  final String title;
  final String submitButtonText;
  final String? initialSubject;
  final String? initialTopic;
  final TimeOfDay? initialStartTime;
  final TimeOfDay? initialEndTime;
  final String? initialCategory;
  final String? initialNotes;
  final bool allowPast;
  final DateTime? targetDate;

  const AddTaskBottomSheet({
    super.key,
    required this.onTaskAdded,
    this.title = 'টাস্ক যুক্ত করুন (Add Task)',
    this.submitButtonText = 'Save',
    this.initialSubject,
    this.initialTopic,
    this.initialStartTime,
    this.initialEndTime,
    this.initialCategory,
    this.initialNotes,
    this.allowPast = false,
    this.targetDate,
  });

  @override
  State<AddTaskBottomSheet> createState() => _AddTaskBottomSheetState();
}

class _AddTaskBottomSheetState extends State<AddTaskBottomSheet> {
  final List<String> _categories = ['Study', 'Work', 'Sports', 'Other'];

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final colorScheme = Theme.of(context).colorScheme;
    final onSurfaceColor = colorScheme.onSurface;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 24.0,
        right: 24.0,
        top: 24.0,
        bottom: bottomInset + 24.0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                widget.title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: onSurfaceColor,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SharedTaskForm(
              categories: _categories,
              submitButtonText: widget.submitButtonText,
              initialSubject: widget.initialSubject,
              initialTopic: widget.initialTopic,
              initialStartTime: widget.initialStartTime,
              initialEndTime: widget.initialEndTime,
              initialCategory: widget.initialCategory,
              initialNotes: widget.initialNotes,
              allowPast: widget.allowPast,
              targetDate: widget.targetDate,
              onSubmit: (Task newTask) {
                widget.onTaskAdded(newTask);
                Navigator.pop(context);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class EditTaskBottomSheet extends StatefulWidget {
  final Task task;
  final Function(Task) onTaskUpdated;

  const EditTaskBottomSheet({
    super.key,
    required this.task,
    required this.onTaskUpdated,
  });

  @override
  State<EditTaskBottomSheet> createState() => _EditTaskBottomSheetState();
}

class _EditTaskBottomSheetState extends State<EditTaskBottomSheet> {
  String? _timeError;
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _subjectController;
  late final TextEditingController _topicController;
  late final TextEditingController _challengesController;
  late final TextEditingController _notesController;
  late final TextEditingController _reasonController;

  TimeOfDay? _startTime;
  TimeOfDay? _endTime;
  late bool _isPrivate;
  late String _selectedCategory;
  String _selectedSubCategory = 'None';

  final List<String> _categories = ['Study', 'Work', 'Sports', 'Other'];
  final List<Map<String, dynamic>> _customFolders = [];
  String? _selectedFolderSubject;
  String? _selectedFolderTopic;

  @override
  void initState() {
    super.initState();
    _subjectController = TextEditingController(
      text: widget.task.subject ?? widget.task.title,
    );
    _topicController = TextEditingController(text: widget.task.topic ?? '');
    _challengesController = TextEditingController(
      text: widget.task.challenges ?? '',
    );
    _notesController = TextEditingController(text: widget.task.notes ?? '');
    _reasonController = TextEditingController();

    if (widget.task.startTime != null) {
      _startTime = TimeOfDay.fromDateTime(widget.task.startTime!);
    }
    if (widget.task.endTime != null) {
      _endTime = TimeOfDay.fromDateTime(widget.task.endTime!);
    }
    _isPrivate = widget.task.isPrivate;
    _selectedCategory = widget.task.category ?? 'Study';
    _loadCustomFolders();
  }

  Future<void> _loadCustomFolders() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('studyFolders')
          .get();
      final folders = snapshot.docs.map((doc) => doc.data()).toList();
      if (mounted) {
        setState(() {
          _customFolders.addAll(folders);
          final folderNames = folders.map((f) => f['name'] as String).toList();

          // Map initial category if it's a folder
          if (folderNames.contains(widget.task.category)) {
            _selectedCategory = 'Study';
            _selectedSubCategory = widget.task.category!;
          } else {
            _selectedCategory = widget.task.category ?? 'Study';
          }
        });
      }
    } catch (e) {
      debugPrint("Error loading custom folders in EditTaskBottomSheet: $e");
    }
  }

  @override
  void dispose() {
    _subjectController.dispose();
    _topicController.dispose();
    _challengesController.dispose();
    _notesController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _pickTime(bool isStart) async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: isStart
          ? (_startTime ?? TimeOfDay.now())
          : (_endTime ?? TimeOfDay.now()),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startTime = picked;
        } else {
          _endTime = picked;
        }
      });
    }
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      if (_startTime == null || _endTime == null) {
        ScaffoldMessenger.of(context).showSnackBar(
           SnackBar(
            content: Text('Please select both Start and End Time.'.tr()),
          ),
        );
        return;
      }

      final now = DateTime.now();
      final start = DateTime(
        now.year,
        now.month,
        now.day,
        _startTime!.hour,
        _startTime!.minute,
      );
      var end = DateTime(
        now.year,
        now.month,
        now.day,
        _endTime!.hour,
        _endTime!.minute,
      );

      if (end.isBefore(start)) {
        end = end.add(const Duration(days: 1));
      }

      // Check if start or end times were changed to a past time
      final bufferTime = now.subtract(const Duration(minutes: 1));
      final bool startChanged =
          widget.task.startTime == null ||
          widget.task.startTime!.hour != _startTime!.hour ||
          widget.task.startTime!.minute != _startTime!.minute;
      final bool endChanged =
          widget.task.endTime == null ||
          widget.task.endTime!.hour != _endTime!.hour ||
          widget.task.endTime!.minute != _endTime!.minute;

      if (startChanged && start.isBefore(bufferTime)) {
        setState(() {
          _timeError = 'Start time cannot be in the past!';
        });
        return;
      }
      if (endChanged && end.isBefore(bufferTime)) {
        setState(() {
          _timeError = 'End time cannot be in the past!';
        });
        return;
      }

      final durationMinutes = end.difference(start).inMinutes;
      final reason = _reasonController.text.trim();
      final updatedNotes =
          widget.task.notes != null && widget.task.notes!.isNotEmpty
          ? '${_notesController.text.trim()}\n[Edit Log: $reason]'
          : '${_notesController.text.trim()}\n[Edit Log: $reason]';

      final updatedComments = List<String>.from(widget.task.comments)
        ..add(reason);

      final updatedTask = widget.task.copyWith(
        title: _subjectController.text.trim(),
        subject: _subjectController.text.trim(),
        topic: _topicController.text.trim(),
        challenges: _challengesController.text.trim(),
        notes: updatedNotes,
        startTime: start,
        endTime: end,
        isPrivate: _isPrivate,
        category:
            (_selectedCategory == 'Study' && _selectedSubCategory != 'None')
            ? _selectedSubCategory
            : _selectedCategory,
        totalDurationMinutes: durationMinutes,
        hasBeenEdited: true, // Mark as edited
        comments: updatedComments,
      );

      widget.onTaskUpdated(updatedTask);
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final colorScheme = Theme.of(context).colorScheme;
    final onSurfaceColor = colorScheme.onSurface;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: true,
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(
            left: 24.0,
            right: 24.0,
            top: 24.0,
            bottom: bottomInset + 24.0,
          ),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(trx('Edit Task (Once)', 'টাস্ক এডিট (শুধু এবার)'),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: onSurfaceColor,
                            ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Subject Name (Read-only)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trx('Subject Name (Read-only)', 'বিষয়ের নাম (বদলানো যাবে না)'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: onSurfaceColor.withValues(alpha: 0.6),
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _subjectController,
                        enabled: false,
                        decoration: InputDecoration(
                          hintText: 'Subject Name',
                          prefixIcon: const Icon(Icons.subject),
                          disabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: onSurfaceColor.withValues(alpha: 0.2),
                            ),
                          ),
                        ),
                        style: TextStyle(
                          color: onSurfaceColor.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Topic Name
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trx('Topic Name', 'টপিকের নাম'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: onSurfaceColor,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _topicController,
                        decoration: InputDecoration(
                          hintText: 'e.g. Chapter 3, Algebra',
                          prefixIcon: const Icon(Icons.title),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        style: TextStyle(color: onSurfaceColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Possible Challenges
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trx('Possible Challenges', 'সম্ভাব্য সমস্যা'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: onSurfaceColor,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _challengesController,
                        decoration: InputDecoration(
                          hintText: 'e.g. Power outage, complex equations',
                          prefixIcon: const Icon(Icons.warning_amber_rounded),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        style: TextStyle(color: onSurfaceColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Task Goal / Notes
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trx('Task Goal / Notes', 'লক্ষ্য / নোট'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: onSurfaceColor,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _notesController,
                        decoration: InputDecoration(
                          hintText: 'e.g. Complete exercise questions 1-10',
                          prefixIcon: const Icon(Icons.notes),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        maxLines: 3,
                        style: TextStyle(color: onSurfaceColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Mandatory Reason for Change
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trx('What/Why did you change? *', 'কী বদলালেন / কেন? *'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: onSurfaceColor,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: _reasonController,
                        decoration: InputDecoration(
                          hintText: 'e.g. Adjusting times, fixing target topic',
                          prefixIcon: const Icon(Icons.history_edu_rounded),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Reason for change is required'
                            : null,
                        style: TextStyle(color: onSurfaceColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Start/End Time pickers
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickTime(true),
                          icon: Icon(Icons.access_time, color: onSurfaceColor),
                          label: Text(
                            _startTime?.format(context) ?? 'Start Time',
                            style: TextStyle(color: onSurfaceColor),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: onSurfaceColor.withValues(alpha: 0.3),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickTime(false),
                          icon: Icon(Icons.access_time, color: onSurfaceColor),
                          label: Text(
                            _endTime?.format(context) ?? 'End Time',
                            style: TextStyle(color: onSurfaceColor),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: onSurfaceColor.withValues(alpha: 0.3),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Category Choice Chips
                  Text(trx('Category', 'ক্যাটাগরি'),
                    style: Theme.of(
                      context,
                    ).textTheme.titleSmall?.copyWith(color: onSurfaceColor),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10.0,
                    children: _categories.map((cat) {
                      final isSelected = _selectedCategory == cat;
                      return ChoiceChip(
                        label: Text(
                          cat.tr(),
                          style: TextStyle(
                            color: isSelected ? Colors.white : onSurfaceColor,
                          ),
                        ),
                        selected: isSelected,
                        selectedColor: colorScheme.primary,
                        backgroundColor: colorScheme.surface,
                        onSelected: (selected) {
                          if (selected) {
                            setState(() {
                              _selectedCategory = cat;
                              if (cat != 'Study') {
                                _selectedSubCategory = 'None';
                              }
                              _selectedFolderSubject = null;
                              _selectedFolderTopic = null;
                            });
                          }
                        },
                      );
                    }).toList(),
                  ),

                  // Sub-category (Folder) Selection
                  if (_selectedCategory == 'Study') ...[
                    const SizedBox(height: 16),
                    Text(trx('Sub-category (Folder)', 'সাব-ক্যাটাগরি (ফোল্ডার)'),
                      style: Theme.of(
                        context,
                      ).textTheme.titleSmall?.copyWith(color: onSurfaceColor),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _selectedSubCategory,
                      items:
                          {
                                'None',
                                ..._customFolders.map(
                                  (f) => f['name'] as String,
                                ),
                              }
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(
                                    c,
                                    style: TextStyle(color: onSurfaceColor),
                                  ),
                                ),
                              )
                              .toList(),
                      onChanged: (v) {
                        setState(() {
                          _selectedSubCategory = v ?? 'None';
                          _selectedFolderSubject = null;
                          _selectedFolderTopic = null;
                        });
                      },
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ],
                  // Syllabus Integration for custom folders
                  Builder(
                    builder: (context) {
                      final matchingFolder = _customFolders.firstWhere(
                        (f) => f['name'] == _selectedSubCategory,
                        orElse: () => {},
                      );
                      final subjects =
                          matchingFolder['subjects'] as List<dynamic>? ?? [];

                      if (matchingFolder.isNotEmpty && subjects.isNotEmpty) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 12),
                            Text(
                              'Select Subject from Syllabus'.tr(),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: onSurfaceColor,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              children: subjects.map((sub) {
                                final subName = sub['name'] as String;
                                final isSubSelected =
                                    _selectedFolderSubject == subName;
                                return ChoiceChip(
                                  label: Text(subName),
                                  selected: isSubSelected,
                                  selectedColor: colorScheme.secondary,
                                  onSelected: (selected) {
                                    setState(() {
                                      _selectedFolderSubject = selected
                                          ? subName
                                          : null;
                                      _selectedFolderTopic = null;
                                      if (selected) {
                                        _subjectController.text = subName;
                                      }
                                    });
                                  },
                                );
                              }).toList(),
                            ),
                            if (_selectedFolderSubject != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                'Select Topic from Syllabus'.tr(),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: onSurfaceColor,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Builder(
                                builder: (context) {
                                  final subMap = subjects.firstWhere(
                                    (s) => s['name'] == _selectedFolderSubject,
                                    orElse: () => {},
                                  );
                                  final topics =
                                      subMap['topics'] as List<dynamic>? ?? [];
                                  if (topics.isEmpty) {
                                    return Text(
                                      'No topics in this subject'.tr(),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ),
                                    );
                                  }
                                  return Wrap(
                                    spacing: 8,
                                    children: topics.map((t) {
                                      final topicName = t['name'] as String;
                                      final isTopicSelected =
                                          _selectedFolderTopic == topicName;
                                      return ChoiceChip(
                                        label: Text(topicName),
                                        selected: isTopicSelected,
                                        selectedColor: colorScheme.secondary
                                            .withValues(alpha: 0.8),
                                        onSelected: (selected) {
                                          setState(() {
                                            _selectedFolderTopic = selected
                                                ? topicName
                                                : null;
                                            if (selected) {
                                              _topicController.text = topicName;
                                            }
                                          });
                                        },
                                      );
                                    }).toList(),
                                  );
                                },
                              ),
                            ],
                          ],
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                  const SizedBox(height: 16),

                  // Private task switch toggle
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(trx('Private Task', 'গোপন টাস্ক'),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: onSurfaceColor,
                      ),
                    ),
                    subtitle: Text(trx('Hide task name from others', 'অন্যদের থেকে টাস্কের নাম লুকান'),
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                    value: _isPrivate,
                    activeThumbColor: colorScheme.primary,
                    onChanged: (val) => setState(() => _isPrivate = val),
                  ),
                  const SizedBox(height: 24),

                  // Submit button
                  ElevatedButton(
                    onPressed: _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(trx('Save Changes', 'পরিবর্তন সংরক্ষণ করুন'),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================
// Active Task Card (অ্যাক্টিভ টাস্ক কার্ড - টাইমারসহ)
// ==========================================
class ActiveTaskCard extends StatefulWidget {
  final Task task;
  final Function(Task) onUpdate;
  final bool showCheckbox;

  const ActiveTaskCard({
    super.key,
    required this.task,
    required this.onUpdate,
    this.showCheckbox = true,
  });

  @override
  State<ActiveTaskCard> createState() => _ActiveTaskCardState();
}

class _ActiveTaskCardState extends State<ActiveTaskCard> {
  Timer? _timer;
  late int _elapsedSeconds;
  late String _status;
  final List<Map<String, dynamic>> _folders = [];

  @override
  void initState() {
    super.initState();
    _elapsedSeconds = widget.task.elapsedSeconds;
    _status = widget.task.status;
    if (_status == 'running') {
      _startTimer(saveToDb: false);
      _addTimeFromNotificationStart();
    }
    _loadFolders();
  }

  /// নোটিফিকেশনের ▶ Start চেপে অ্যাপ বন্ধ অবস্থায় যতক্ষণ পড়েছেন, সেই সময় যোগ করা
  Future<void> _addTimeFromNotificationStart() async {
    final extra = await TaskNotificationActions.consumeBackgroundSeconds(widget.task.id);
    if (extra <= 0 || !mounted) return;
    setState(() => _elapsedSeconds += extra);
    widget.onUpdate(widget.task.copyWith(status: 'running', elapsedSeconds: _elapsedSeconds));
  }

  // সব টাস্ক কার্ড একই ফোল্ডার তালিকা ব্যবহার করে, তাই একবার এনে কিছুক্ষণ মেমোরিতে রাখা হয়
  // (আগে প্রতিটা কার্ড আলাদা করে Firestore থেকে আনত, এতে হোম স্ক্রিন ধীর হতো)
  static List<Map<String, dynamic>>? _foldersCache;
  static DateTime? _foldersCacheAt;
  static Future<List<Map<String, dynamic>>>? _foldersInFlight;

  static Future<List<Map<String, dynamic>>> _fetchFoldersCached(String uid) {
    final fresh = _foldersCacheAt != null &&
        DateTime.now().difference(_foldersCacheAt!) < const Duration(minutes: 5);
    if (_foldersCache != null && fresh) return Future.value(_foldersCache!);
    return _foldersInFlight ??= FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('studyFolders')
        .get()
        .then((snapshot) {
      _foldersCache = snapshot.docs.map((doc) => doc.data()).toList();
      _foldersCacheAt = DateTime.now();
      return _foldersCache!;
    }).whenComplete(() => _foldersInFlight = null);
  }

  Future<void> _loadFolders() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final list = await _fetchFoldersCached(user.uid);
      if (mounted) {
        setState(() {
          _folders.addAll(list);
        });
      }
    } catch (e) {
      debugPrint("Error loading folders in ActiveTaskCard: $e");
    }
  }

  Color _getCategoryColor(String category) {
    for (var folder in _folders) {
      if (folder['name'] == category && folder['color'] != null) {
        try {
          return Color(int.parse(folder['color'].replaceFirst('#', '0xFF')));
        } catch (_) {}
      }
    }
    switch (category) {
      case 'Study':
        return const Color(0xFF6366F1);
      case 'Work':
        return const Color(0xFFD97706);
      case 'Sports':
        return const Color(0xFF10B981);
      default:
        return Colors.blueGrey;
    }
  }

  @override
  void didUpdateWidget(covariant ActiveTaskCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // ড্যাশবোর্ডের ডাটাবেজ আপডেট হলে কার্ডের স্টেট সিঙ্ক করা
    if (oldWidget.task.id != widget.task.id) {
      _timer?.cancel();
      _elapsedSeconds = widget.task.elapsedSeconds;
      _status = widget.task.status;
      if (_status == 'running') {
        _startTimer(saveToDb: false);
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onTaskTimerComplete() {
    SoundPlayer.playAlarmNotificationSound(looping: true);

    // Automatically update the task status to paused
    widget.onUpdate(
      widget.task.copyWith(status: 'paused', elapsedSeconds: _elapsedSeconds),
    );
    if (mounted) {
      setState(() {
        _status = 'paused';
      });
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          trx('⏰ Task Finished!', '⏰ টাস্কের সময় শেষ!'),
          style: const TextStyle(fontWeight: FontWeight.bold),
          textAlign: TextAlign.center,
        ),
        content: Text(
          trx('Time is up for "${widget.task.title}".', 'আপনার টাস্ক "${widget.task.title}" এর সময় শেষ হয়েছে।'),
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          ElevatedButton(
            onPressed: () {
              SoundPlayer.stopAlarm();
              Navigator.pop(ctx);
              _showDoneDialog(); // Show completion notes dialog
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            child: Text(
              trx('⏹ Stop Alarm & Complete', '⏹ অ্যালার্ম বন্ধ করে শেষ করুন'),
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  void _startTimer({bool saveToDb = true}) {
    if (!mounted) return;
    setState(() {
      _status = 'running';
    });
    if (saveToDb) {
      widget.onUpdate(
        widget.task.copyWith(
          status: 'running',
          elapsedSeconds: _elapsedSeconds,
        ),
      );
    }
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        final totalTargetSeconds = widget.task.totalDurationMinutes * 60;
        setState(() {
          _elapsedSeconds++;
        });
        if (totalTargetSeconds > 0 && _elapsedSeconds >= totalTargetSeconds) {
          _timer?.cancel();
          _onTaskTimerComplete();
        } else if (_elapsedSeconds > 0 && _elapsedSeconds % 30 == 0) {
          widget.onUpdate(
            widget.task.copyWith(
              status: 'running',
              elapsedSeconds: _elapsedSeconds,
            ),
          );
        }
      }
    });
  }

  void _pauseTimer() {
    _timer?.cancel();
    setState(() {
      _status = 'paused';
    });
    widget.onUpdate(
      widget.task.copyWith(status: 'paused', elapsedSeconds: _elapsedSeconds),
    );
  }

  void _showMissedTaskWarningDialog() {
    String formatTime(DateTime? dt) {
      if (dt == null) return '';
      return DateFormat('h:mm a').format(dt);
    }

    String formatDate(DateTime? dt) {
      if (dt == null) return '';
      return DateFormat('MMM d, yyyy').format(dt);
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.orange,
                size: 28,
              ),
              const SizedBox(width: 8),
              Text(
                'Missed Task Alert'.tr(),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'This was a missed task.'.tr(),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 12),
              if (widget.task.startTime != null) ...[
                Text(
                  '${'Scheduled Start Time'.tr()}:',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: Colors.grey,
                  ),
                ),
                Text(
                  '${formatDate(widget.task.startTime)} at ${formatTime(widget.task.startTime)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
              ],
              if (widget.task.endTime != null) ...[
                Text(
                  '${'Scheduled End Time'.tr()}:',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: Colors.grey,
                  ),
                ),
                Text(
                  '${formatDate(widget.task.endTime)} at ${formatTime(widget.task.endTime)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                'Do you want to start it now?'.tr(),
                style: const TextStyle(fontSize: 14),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                'No'.tr(),
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _startTimer(saveToDb: true);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                'Yes, Start'.tr(),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }

  void _showDoneDialog() {
    bool wasRunning = _status == 'running';
    if (wasRunning) _timer?.cancel();

    final TextEditingController noteController = TextEditingController();
    int totalTargetSeconds = widget.task.totalDurationMinutes * 60;
    double progress = totalTargetSeconds > 0
        ? _elapsedSeconds / totalTargetSeconds
        : 0.0;
    bool canReset = progress < 0.70; // ৭০% এর কম হলে রিসেট বাটন দেখাবে

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: Text(
            'Complete Task'.tr(),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Did you face any challenges? (Notes)'.tr()),
              const SizedBox(height: 10),
              TextField(
                controller: noteController,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: 'Write your notes here...'.tr(),
                ),
              ),
            ],
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            if (canReset)
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  setState(() {
                    _elapsedSeconds = 0;
                    _status = 'pending';
                  });
                  widget.onUpdate(
                    widget.task.copyWith(status: 'pending', elapsedSeconds: 0),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red,
                  side: const BorderSide(color: Colors.red, width: 1.5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(trx('Reset', 'রিসেট'),
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
              )
            else
              const SizedBox.shrink(),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    if (wasRunning) _startTimer(saveToDb: false);
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(
                      context,
                    ).colorScheme.onSurfaceVariant,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    textStyle: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  child: Text(trx('Cancel', 'বাতিল')),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () async {
                    Navigator.pop(context);
                    _timer?.cancel();

                    final completedTask = widget.task.copyWith(
                      status: 'completed',
                      isCompleted: true,
                      elapsedSeconds: _elapsedSeconds,
                      completedDurationMinutes: _elapsedSeconds ~/ 60,
                      completionNote: noteController.text.trim(),
                    );

                    widget.onUpdate(completedTask);

                    try {
                      final res = await GamificationService.awardXP(
                        GamificationService.xpTaskComplete,
                        reason: 'task_complete',
                      );
                      if (context.mounted && res.isNotEmpty) {
                        final int xpAwarded = res['xpAwarded'] ?? 0;
                        final List<String> newBadges = List<String>.from(
                          res['newBadges'] ?? [],
                        );

                        String message = '🎉 Task Completed! +$xpAwarded XP';
                        if (newBadges.isNotEmpty) {
                          message +=
                              '\n🏆 Unlocked new badge(s): ${newBadges.join(", ")}!';
                        }

                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              message,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            backgroundColor: Theme.of(
                              context,
                            ).colorScheme.primary,
                            duration: const Duration(seconds: 4),
                          ),
                        );
                      }
                    } catch (e) {
                      debugPrint('Error awarding XP: $e');
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                  child: Text(trx('Submit & Done', 'জমা দিন ও শেষ'),
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _editTask() {
    if (widget.task.hasBeenEdited) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => EditTaskBottomSheet(
        task: widget.task,
        onTaskUpdated: widget.onUpdate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isPartnerTask = widget.task.id.startsWith('partner_');
    final bool isRoomAdmin = widget.task.id.contains('_admin_');
    final bool isEditDisabled =
        widget.task.hasBeenEdited || (isPartnerTask && !isRoomAdmin);

    final double btnFontSize = isPartnerTask ? 11.0 : 13.0;
    final double btnIconSize = isPartnerTask ? 14.0 : 18.0;
    // আঙুলে চাপার জন্য বাটন একটু উঁচু (৪৪-৪৬dp), প্রস্থ আগের মতোই
    final double btnHeight = isPartnerTask ? 40.0 : 46.0;
    final EdgeInsetsGeometry btnPadding = isPartnerTask
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 0)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 0);

    int totalTargetSeconds = widget.task.totalDurationMinutes * 60;
    int remainingSeconds = totalTargetSeconds - _elapsedSeconds;
    bool isOverdue = remainingSeconds < 0;

    double progress = totalTargetSeconds > 0
        ? (_elapsedSeconds / totalTargetSeconds)
        : 0.0;
    if (progress > 1.0) progress = 1.0;

    String formatTime(int seconds) {
      int absSeconds = seconds.abs();
      int m = absSeconds ~/ 60;
      int s = absSeconds % 60;
      return '$m:${s.toString().padLeft(2, '0')}';
    }

    String timeText = formatTime(remainingSeconds);
    if (isOverdue) timeText = '-$timeText'; // মাইনাস টাইম

    String dateText = '';
    if (widget.task.startTime != null) {
      dateText = DateFormat('MMM d, h:mm a').format(widget.task.startTime!);
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Title and Actions
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.showCheckbox &&
                    widget.task.id.startsWith('partner_')) ...[
                  SizedBox(
                    height: 24,
                    width: 24,
                    child: Checkbox(
                      value: widget.task.isCompleted,
                      onChanged: (newValue) {
                        widget.onUpdate(
                          widget.task.copyWith(
                            isCompleted: newValue == true,
                            status: newValue == true ? 'completed' : 'pending',
                          ),
                        );
                      },
                      activeColor: Colors.green,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    widget.task.subject ?? widget.task.title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      decoration:
                          (widget.task.id.startsWith('partner_') &&
                              widget.task.isCompleted)
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 2),
                // Bell icon (Notification)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    // Toggle alarmEnabled
                    widget.onUpdate(
                      widget.task.copyWith(
                        alarmEnabled: !widget.task.alarmEnabled,
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      widget.task.alarmEnabled
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_off_rounded,
                      size: 20,
                      color: widget.task.alarmEnabled
                          ? Theme.of(context).colorScheme.primary
                          : Colors.grey,
                    ),
                  ),
                ),
                // Open in full view icon
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TaskDetailsScreen(
                          task: widget.task,
                          onUpdate: widget.onUpdate,
                        ),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      Icons.open_in_new_rounded,
                      size: 20,
                      color: Theme.of(context).colorScheme.secondary,
                    ),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () async {
                    final isPartner = widget.task.id.startsWith('partner_');
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(
                          isPartner
                              ? 'Delete Shared Task (শেয়ার্ড টাস্ক মুছুন)'.tr()
                              : 'Delete Task (টাস্ক মুছুন)'.tr(),
                        ),
                        content: Text(
                          isPartner
                              ? 'Are you sure you want to delete this shared task?'
                                    .tr()
                              : 'Are you sure you want to delete this task?'
                                    .tr(),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: Text('No'.tr()),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.red,
                            ),
                            child: Text('Yes, Delete'.tr()),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      final messenger = ScaffoldMessenger.of(context);
                      DocumentReference<Map<String, dynamic>>? routineRef;
                      Map<String, dynamic>? removedTaskMap;
                      int removedIndex = -1;
                      DocumentReference<Map<String, dynamic>>? partnerRef;
                      Map<String, dynamic>? partnerData;
                      try {
                        final user = FirebaseAuth.instance.currentUser;
                        if (user != null) {
                          // 1. Delete from user's local daily routine for today
                          final todayDocId = DateFormat(
                            'yyyy-MM-dd',
                          ).format(DateTime.now());
                          final docRef = FirebaseFirestore.instance
                              .collection('users')
                              .doc(user.uid)
                              .collection('dailyRoutines')
                              .doc(todayDocId);

                          final snapshot = await docRef.get();
                          if (snapshot.exists) {
                            DailyRoutine routine = DailyRoutine.fromMap(
                              snapshot.data()!,
                              snapshot.id,
                            );
                            removedIndex = routine.tasks.indexWhere(
                              (t) => t.id == widget.task.id,
                            );
                            if (removedIndex >= 0) {
                              removedTaskMap = routine.tasks[removedIndex].toMap();
                            }
                            routine.tasks.removeWhere(
                              (t) => t.id == widget.task.id,
                            );
                            routineRef = docRef;
                            await docRef.update({
                              'tasks': routine.tasks
                                  .map((t) => t.toMap())
                                  .toList(),
                            });
                          }
                        }

                        // 2. If partner task and user is admin, delete from partner room
                        if (isPartner) {
                          final parts = widget.task.id.split('_');
                          if (parts.length >= 4) {
                            final roomCode = parts[1];
                            final role = parts[2];
                            final docId = parts.sublist(3).join('_');

                            if (role == 'admin') {
                              final pRef = FirebaseFirestore.instance
                                  .collection('partner_rooms')
                                  .doc(roomCode)
                                  .collection('tasks')
                                  .doc(docId);
                              partnerData = (await pRef.get()).data();
                              partnerRef = pRef;
                              await pRef.delete();
                            }
                          }
                        }

                        // মোছার পরে Undo
                        showUndoSnackBar(
                          messenger,
                          'Task deleted successfully.'.tr(),
                          () async {
                            if (routineRef != null && removedTaskMap != null) {
                              final snap = await routineRef.get();
                              final List<dynamic> tasks =
                                  List<dynamic>.from(snap.data()?['tasks'] ?? []);
                              final idx = removedIndex.clamp(0, tasks.length);
                              tasks.insert(idx, removedTaskMap);
                              await routineRef.update({'tasks': tasks});
                            }
                            if (partnerRef != null && partnerData != null) {
                              await partnerRef.set(partnerData);
                            }
                          },
                        );
                      } catch (e) {
                        debugPrint("Error deleting task: $e");
                      }
                    }
                  },
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      size: 20,
                      color: Colors.redAccent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Row 2: Tags and Date
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Tags
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (widget.task.category != null &&
                            widget.task.category!.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _getCategoryColor(
                                widget.task.category!,
                              ).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: _getCategoryColor(
                                  widget.task.category!,
                                ).withValues(alpha: 0.2),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              widget.task.category!.tr(),
                              style: TextStyle(
                                color: _getCategoryColor(widget.task.category!),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        if (widget.task.topic != null &&
                            widget.task.topic!.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.blueGrey.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Colors.blueGrey.withValues(alpha: 0.2),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              widget.task.topic!,
                              style: const TextStyle(
                                color: Colors.blueGrey,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Date
                Text(
                  dateText,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Row 3: Duration info right above progress bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Duration text (Slightly larger than progress percentage)
                Text(
                  '${widget.task.totalDurationMinutes} min',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                // Stopwatch timer text
                Text(
                  timeText,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: isOverdue
                        ? Colors.red
                        : Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),

            // Row 4: Progress Bar
            Row(
              children: [
                Text(
                  '${(progress * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: LinearProgressIndicator(
                    value: progress,
                    backgroundColor: Colors.grey.shade300,
                    color: Theme.of(context).colorScheme.primary,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Row 5: Control Buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                if (_status == 'pending' || _status == 'paused') ...[
                  Flexible(
                    child: ElevatedButton.icon(
                      icon: Icon(
                        _status == 'paused'
                            ? Icons.play_arrow_rounded
                            : Icons.play_circle_fill_rounded,
                        size: btnIconSize,
                      ),
                      label: Text(
                        (_status == 'paused' ? 'Resume' : 'Start').tr(),
                        style: TextStyle(
                          fontSize: btnFontSize,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: () {
                        final now = DateTime.now();
                        double progress = widget.task.totalDurationMinutes > 0
                            ? (_elapsedSeconds /
                                  (widget.task.totalDurationMinutes * 60))
                            : 0.0;
                        bool isMissed =
                            widget.task.endTime != null &&
                            widget.task.endTime!.isBefore(now) &&
                            progress < 0.1;

                        if (isMissed && _status == 'pending') {
                          _showMissedTaskWarningDialog();
                        } else {
                          _startTimer(saveToDb: true);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.1),
                        foregroundColor: Theme.of(context).colorScheme.primary,
                        elevation: 0,
                        minimumSize: Size(0, btnHeight),
                        padding: btnPadding,
                      ),
                    ),
                  ),
                ] else if (_status == 'running') ...[
                  Flexible(
                    child: ElevatedButton.icon(
                      icon: Icon(Icons.pause_rounded, size: btnIconSize),
                      label: Text(
                        'Pause'.tr(),
                        style: TextStyle(
                          fontSize: btnFontSize,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _pauseTimer,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFEF3C7), // Light Amber
                        foregroundColor: const Color(0xFFD97706), // Amber 600
                        elevation: 0,
                        minimumSize: Size(0, btnHeight),
                        padding: btnPadding,
                      ),
                    ),
                  ),
                ],

                Flexible(
                  child: ElevatedButton.icon(
                    icon: Icon(
                      Icons.check_circle_outline_rounded,
                      size: btnIconSize,
                    ),
                    label: Text(
                      'Done'.tr(),
                      style: TextStyle(
                        fontSize: btnFontSize,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    onPressed: _showDoneDialog,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDCFCE7), // Light Green
                      foregroundColor: const Color(0xFF16A34A), // Green 600
                      elevation: 0,
                      minimumSize: Size(0, btnHeight),
                      padding: btnPadding,
                    ),
                  ),
                ),

                Flexible(
                  child: ElevatedButton.icon(
                    icon: Icon(Icons.edit_rounded, size: btnIconSize - 2),
                    label: Text(
                      'Edit'.tr(),
                      style: TextStyle(
                        fontSize: btnFontSize,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    onPressed: isEditDisabled ? null : _editTask,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isEditDisabled
                          ? Colors.grey.shade200
                          : Theme.of(
                              context,
                            ).colorScheme.primary.withValues(alpha: 0.1),
                      foregroundColor: isEditDisabled
                          ? Colors.grey
                          : Theme.of(context).colorScheme.primary,
                      elevation: 0,
                      minimumSize: Size(0, btnHeight),
                      padding: btnPadding,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
