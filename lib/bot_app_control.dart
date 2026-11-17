part of 'bot_chat_screen.dart';

/// বট থেকে অ্যাপ নিয়ন্ত্রণ: রিমাইন্ডার, রুটিনের বাড়তি কাজ, ঘুম, শিট-মোড, সেটিংস,
/// নামাজ/অভিধান/খবর, সোশ্যাল। আদেশ বোঝে [BotCommandParser]; এখানে কাজটা হয়।
/// নিয়ম: প্রতিটা কাজের পরে বলি কী করলাম + ফেরানোর বাটন; অন্যকে কিছু পাঠানোর আগে জিজ্ঞেস।
extension _AppControlBot on _BotChatScreenState {
  String _hm(DateTime t) => _clock(t);
  String _when(DateTime t) {
    final day = RoutineAssistant.dayOf(t);
    final today = RoutineAssistant.dayOf(DateTime.now());
    return day == today ? _hm(t) : '${_dayLabel(t)} ${_hm(t)}';
  }

  static const _weekdayBn = {1: 'সোমবার', 2: 'মঙ্গলবার', 3: 'বুধবার', 4: 'বৃহস্পতিবার', 5: 'শুক্রবার', 6: 'শনিবার', 7: 'রবিবার'};
  static const _weekdayEn = {1: 'Monday', 2: 'Tuesday', 3: 'Wednesday', 4: 'Thursday', 5: 'Friday', 6: 'Saturday', 7: 'Sunday'};
  String _wd(int d) => _bn ? _weekdayBn[d]! : _weekdayEn[d]!;

  DocumentReference<Map<String, dynamic>>? get _me {
    final u = FirebaseAuth.instance.currentUser;
    return u == null ? null : FirebaseFirestore.instance.collection('users').doc(u.uid);
  }

  Future<void> _handleBotCommand(BotCommand c) async {
    try {
      switch (c.type) {
        // ---------- ১১ রিমাইন্ডার ----------
        case BotCmd.reminderAdd:
          await _cmdReminderAdd(c);
        case BotCmd.reminderList:
        case BotCmd.reminderCancel:
          await _cmdReminderList(cancelMode: c.type == BotCmd.reminderCancel);
        // ---------- ১ রুটিন ----------
        case BotCmd.taskStart:
          await _cmdTaskStart(c.subject);
        case BotCmd.weeklyAdd:
          await _cmdWeeklyAdd(c);
        case BotCmd.weeklyRemove:
          await _cmdWeeklyRemove(c);
        case BotCmd.taskAlarm:
        case BotCmd.taskTopic:
          await _cmdTaskEdit(c);
        case BotCmd.pastSummary:
          await _cmdPast(c);
        // ---------- ৩ ঘুম ----------
        case BotCmd.sleepSet:
          await _cmdSleepSet(c.at, c.at2);
        case BotCmd.alarmSet:
          await _cmdSleepSet(null, c.at);
        case BotCmd.alarmOff:
          await _cmdAlarmOff();
        case BotCmd.sleepNow:
          await _cmdSleepNow();
        case BotCmd.sleepWake:
          await _cmdSleepWake();
        case BotCmd.sleepHistory:
          await _cmdSleepHistory(c.n);
        // ---------- ৮ শিট ----------
        case BotCmd.sheetMode:
          await _cmdSheetMode(c.value);
        case BotCmd.openSheet:
          await _cmdOpenSheet(c.subject);
        // ---------- ৯ সেটিংস ----------
        case BotCmd.setLanguage:
        case BotCmd.setTheme:
        case BotCmd.textSize:
        case BotCmd.nightlySummary:
        case BotCmd.focusScreen:
        case BotCmd.sound:
        case BotCmd.vibration:
          await _cmdSetting(c);
        // ---------- ১০ ----------
        case BotCmd.nextPrayer:
          await _cmdNextPrayer(c.subject);
        case BotCmd.prayerReminder:
          await _cmdPrayerReminder(c.subject, c.n);
        case BotCmd.dictionary:
          await _cmdDictionary(c.subject);
        case BotCmd.news:
          await _cmdNews();
        // ---------- ১২ সোশ্যাল ----------
        case BotCmd.sendMessage:
          await _cmdSendMessage(c.subject, c.text);
        case BotCmd.myRank:
          await _cmdRank(c.value == 'week');
        case BotCmd.unread:
          await _cmdUnread();
        case BotCmd.friendRequests:
          await _cmdFriendRequests();
        case BotCmd.forumAsk:
          _botSay(trx('📝 Post this in the Q&A Forum?\n\n"${c.text}"', '📝 প্রশ্ন-উত্তর ফোরামে এটা পোস্ট করব?\n\n"${c.text}"'), actions: [
            _act(trx('🌐 Post for everyone', '🌐 সবার জন্য পোস্ট'), 'forum_post', {'text': c.text, 'friends': false}),
            _act(trx('👥 Friends only', '👥 শুধু ফ্রেন্ড'), 'forum_post', {'text': c.text, 'friends': true}),
          ]);
        case BotCmd.openStudyRoom:
          if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => const StudyRoomScreen()));
      }
    } catch (e) {
      debugPrint('Bot command failed: $e');
      _botSay(trx('⚠️ Could not do that: $e', '⚠️ কাজটা করা গেল না: $e'));
    }
  }

  // =============== ১১ রিমাইন্ডার ===============
  Future<void> _cmdReminderAdd(BotCommand c) async {
    final text = c.text.isEmpty ? trx('Reminder', 'রিমাইন্ডার') : c.text;
    if (c.at == null) {
      _botSay(trx('⏰ When should I remind you about "$text"?', '⏰ "$text" কখন মনে করাব?'), actions: [
        _act(trx('in 30 min', '৩০ মিনিট পরে'), 'fill', {'text': trx('remind me in 30 min to $text', '৩০ মিনিট পরে মনে করিয়ে দিও $text')}),
        _act(trx('at 9pm', 'রাত ৯টায়'), 'fill', {'text': trx('remind me at 9pm to $text', 'রাত ৯টায় মনে করিয়ে দিও $text')}),
      ]);
      return;
    }
    if (c.value == 'alarm') {
      // এক বারের অ্যালার্ম / টাইমার (সকালের ওঠার সময় বদলায় না)
      final a = await ReminderService.add(c.at!, text, title: trx('⏰ Alarm', '⏰ অ্যালার্ম'));
      final left = a.at.difference(DateTime.now());
      final inText = left.inMinutes < 1 ? _d(trx('${left.inSeconds} sec', '${left.inSeconds} সেকেন্ড')) : _mins(left.inMinutes + (left.inSeconds % 60 > 0 ? 1 : 0));
      _botSay(trx('⏰ Alarm set for ${_when(a.at)} (in $inText).', '⏰ অ্যালার্ম দিলাম: ${_when(a.at)} ($inText পরে)।'),
          actions: [_act(trx('↩ Cancel', '↩ বাতিল'), 'rem_cancel', {'id': a.id})]);
      return;
    }
    final r = await ReminderService.add(c.at!, text);
    _botSay(trx('⏰ Okay! I\'ll remind you ${_when(r.at)}: **$text**', '⏰ ঠিক আছে! ${_when(r.at)}-এ মনে করাব: **$text**'),
        actions: [_act(trx('↩ Cancel', '↩ বাতিল'), 'rem_cancel', {'id': r.id})]);
  }

  Future<void> _cmdReminderList({bool cancelMode = false}) async {
    final list = await ReminderService.upcoming();
    if (list.isEmpty) {
      _botSay(trx('📭 No upcoming reminders. Try: _remind me in 30 min to drink water_', '📭 সামনে কোনো রিমাইন্ডার নেই। লিখে দেখুন: _৩০ মিনিট পরে মনে করিয়ে দিও পানি খেতে_'));
      return;
    }
    final b = StringBuffer(trx('⏰ **Upcoming reminders**', '⏰ **সামনের রিমাইন্ডার**'));
    for (final r in list.take(10)) {
      b.write('\n• ${_when(r.at)} — ${r.text}');
    }
    if (cancelMode) b.write(trx('\n\nWhich one should I cancel?', '\n\nকোনটা বাতিল করব?'));
    _botSay(b.toString(), actions: [
      for (final r in list.take(5))
        _act('✖ ${_hm(r.at)} ${r.text.length > 18 ? '${r.text.substring(0, 18)}…' : r.text}', 'rem_cancel', {'id': r.id}),
    ]);
  }

  // =============== ১ রুটিন ===============
  Future<void> _cmdTaskStart(String subject) async {
    final today = RoutineAssistant.dayOf(DateTime.now());
    final tasks = await RoutineAssistant.loadDay(today);
    final found = RoutineIntentParser.findTasks(tasks, subject).where((t) => !(t.isCompleted || t.status == 'completed')).toList();
    if (found.isEmpty) {
      final now = DateTime.now();
      _botSay(trx('🔍 "$subject" is not in today\'s routine. Add it now for 1 hour?', '🔍 আজকের রুটিনে "$subject" নেই। এখন থেকে ১ ঘণ্টার জন্য যোগ করে শুরু করব?'),
          actions: [_act(trx('➕ Add & start', '➕ যোগ করে শুরু'), 'add_start', {'raw': '$subject ${DateFormat('H:mm').format(now)} 1 hour'})]);
      return;
    }
    if (found.length > 1) {
      _botSay(trx('Which one?', 'কোনটা শুরু করব?'),
          actions: [for (final t in found.take(5)) _act('▶ ${_name(t)} · ${_range(t)}', 'start', _taskData(today, t))]);
      return;
    }
    final t = found.first;
    await RoutineAssistant.start(today, t);
    _botSay(trx('▶ Started **${_name(t)}** (${_range(t)}). The timer is running on Home. Good luck!', '▶ **${_name(t)}** শুরু হলো (${_range(t)})। Home-এ টাইমার চলছে। শুভকামনা!'),
        actions: [_act(trx('✓ Done', '✓ শেষ করেছি'), 'complete', _taskData(today, t))]);
  }

  CollectionReference<Map<String, dynamic>> _weeklyCol(int weekday) =>
      _me!.collection('weeklyRoutines').doc(_weekdayEn[weekday]).collection('tasks');

  Future<void> _cmdWeeklyAdd(BotCommand c) async {
    if (_me == null) return;
    final start = c.at!, end = c.at2!;
    final mins = end.difference(start).inMinutes;
    final ids = <String, String>{};
    for (final d in c.weekdays) {
      // সাপ্তাহিক রুটিনে তারিখের দরকার নেই, তবু সেই দিনের সামনের তারিখ বসাই
      final now = DateTime.now();
      final diff = (d - now.weekday) % 7;
      final day = DateTime(now.year, now.month, now.day + diff);
      final s = DateTime(day.year, day.month, day.day, start.hour, start.minute);
      final t = Task(
        id: '${DateTime.now().microsecondsSinceEpoch}_$d',
        title: c.subject,
        subject: c.subject,
        topic: '',
        notes: '',
        challenges: '',
        startTime: s,
        endTime: s.add(Duration(minutes: mins)),
        category: 'Study',
        totalDurationMinutes: mins,
        alarmEnabled: true,
      );
      await _weeklyCol(d).doc(t.id).set(t.toMap());
      ids['$d'] = t.id;
    }
    final days = c.weekdays.length == 7 ? trx('every day', 'প্রতিদিন') : c.weekdays.map(_wd).join(', ');
    _botSay(
      trx('🔁 Added to your weekly routine: **${c.subject}**, $days, ${_hm(start)} (${_mins(mins)}).',
          '🔁 সাপ্তাহিক রুটিনে যোগ হলো: **${c.subject}**, $days, ${_hm(start)} (${_mins(mins)})।'),
      actions: [_act(trx('↩ Undo', '↩ বাতিল'), 'weekly_undo_add', {'ids': ids})],
    );
  }

  Future<void> _cmdWeeklyRemove(BotCommand c) async {
    if (_me == null) return;
    final removed = <Map<String, dynamic>>[];
    for (final d in c.weekdays) {
      final snap = await _weeklyCol(d).get();
      for (final doc in snap.docs) {
        final m = doc.data();
        if (RoutineIntentParser.mentions('${m['title'] ?? ''} ${m['subject'] ?? ''}', c.subject)) {
          removed.add({'d': d, 'id': doc.id, 'data': _jsonSafe(m)});
          await doc.reference.delete();
        }
      }
    }
    if (removed.isEmpty) {
      _botSay(trx('🔍 No "${c.subject}" in the weekly routine for ${c.weekdays.map(_wd).join(', ')}.',
          '🔍 ${c.weekdays.map(_wd).join(', ')}-এর সাপ্তাহিক রুটিনে "${c.subject}" পাইনি।'));
      return;
    }
    _botSay(_d(trx('🗑️ Removed ${removed.length} "${c.subject}" task(s) from the weekly routine.', '🗑️ সাপ্তাহিক রুটিন থেকে "${c.subject}" মুছলাম (${removed.length}টা)।')),
        actions: [_act(trx('↩ Undo', '↩ ফেরত আনো'), 'weekly_restore', {'items': removed})]);
  }

  /// Firestore Timestamp → মিলিসেকেন্ড (বাটনের ডেটা JSON-এ রাখা যায় এমন)
  Map<String, dynamic> _jsonSafe(Map<String, dynamic> m) => {
        for (final e in m.entries) e.key: e.value is Timestamp ? {'_ts': (e.value as Timestamp).millisecondsSinceEpoch} : e.value,
      };
  Map<String, dynamic> _fromJsonSafe(Map<String, dynamic> m) => {
        for (final e in m.entries)
          e.key: (e.value is Map && (e.value as Map).containsKey('_ts')) ? Timestamp.fromMillisecondsSinceEpoch((e.value as Map)['_ts'] as int) : e.value,
      };

  Future<void> _cmdTaskEdit(BotCommand c) async {
    final today = RoutineAssistant.dayOf(DateTime.now());
    final tasks = await RoutineAssistant.loadDay(today);
    final found = RoutineIntentParser.findTasks(tasks, c.subject);
    if (found.isEmpty) {
      _botSay(trx('🔍 "${c.subject}" is not in today\'s routine.', '🔍 আজকের রুটিনে "${c.subject}" পাইনি।'));
      return;
    }
    final t = found.first;
    Task updated;
    String msg;
    if (c.type == BotCmd.taskAlarm) {
      updated = t.copyWith(alarmEnabled: c.flag);
      msg = c.flag
          ? trx('🔔 Alarm on for **${_name(t)}** (${_range(t)}).', '🔔 **${_name(t)}**-এর অ্যালার্ম চালু (${_range(t)})।')
          : trx('🔕 Alarm off for **${_name(t)}**.', '🔕 **${_name(t)}**-এর অ্যালার্ম বন্ধ।');
    } else if (c.value == 'note') {
      final notes = [if ((t.notes ?? '').trim().isNotEmpty) t.notes!.trim(), c.text].join('\n');
      updated = t.copyWith(notes: notes);
      msg = trx('📝 Note added to **${_name(t)}**: ${c.text}', '📝 **${_name(t)}**-এ নোট যোগ হলো: ${c.text}');
    } else {
      updated = t.copyWith(topic: c.text);
      msg = trx('📌 Topic for **${_name(t)}**: ${c.text}', '📌 **${_name(t)}**-এর টপিক: ${c.text}');
    }
    await RoutineAssistant.replaceTask(today, updated);
    _botSay(msg, actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'undo', _taskData(today, t))]);
  }

  Future<void> _cmdPast(BotCommand c) async {
    final today = RoutineAssistant.dayOf(DateTime.now());
    final days = <DateTime>[];
    if (c.value == 'this') {
      // সপ্তাহ শনিবার থেকে
      var d = today;
      while (d.weekday != DateTime.saturday) {
        d = d.subtract(const Duration(days: 1));
      }
      for (var x = d; x.isBefore(today); x = x.add(const Duration(days: 1))) {
        days.add(x);
      }
    } else {
      for (var i = c.n; i >= 1; i--) {
        days.add(today.subtract(Duration(days: i)));
      }
    }
    final b = StringBuffer();
    final carry = <Map<String, dynamic>>[];
    var total = 0, done = 0;
    for (final d in days) {
      final tasks = (await RoutineAssistant.loadDay(d)).where((t) => !t.id.startsWith('log_')).toList();
      total += tasks.length;
      done += tasks.where((t) => t.isCompleted || t.status == 'completed').length;
      final left = tasks.where((t) => !(t.isCompleted || t.status == 'completed')).toList();
      if (left.isEmpty) continue;
      b.write('\n• **${_d(DateFormat('EEE d MMM', _bn ? 'bn' : 'en').format(d))}**: ${left.map(_name).join(', ')}');
      for (final t in left.take(6)) {
        carry.add(_taskData(d, t));
      }
    }
    final head = _d(trx('📅 ${days.length == 1 ? 'Yesterday' : 'Those days'}: $done of $total tasks done.',
        '📅 ${days.length == 1 ? 'গতকাল' : 'ওই দিনগুলোতে'}: $totalটার মধ্যে $doneটা শেষ।'));
    if (b.isEmpty) {
      _botSay('$head\n\n${trx('🎉 Nothing was left undone.', '🎉 কিছুই বাকি ছিল না।')}');
      return;
    }
    _botSay('$head\n\n${trx('⚠️ Left undone:', '⚠️ বাকি ছিল:')}$b', actions: [
      if (carry.isNotEmpty) _act(_d(trx('📥 Bring ${carry.length} to today', '📥 ${carry.length}টা আজকে আনো')), 'carry_today', {'items': carry}),
    ]);
  }

  // =============== ৩ ঘুম ===============
  String _tod(DateTime t) => TimeOfDay(hour: t.hour, minute: t.minute).toString();

  Future<void> _cmdSleepSet(DateTime? bed, DateTime? wake) async {
    final prefs = await SharedPreferences.getInstance();
    final oldBed = prefs.getString('bed_time');
    final oldWake = prefs.getString('morning_time');
    if (bed != null) await prefs.setString('bed_time', _tod(bed));
    if (wake != null) await prefs.setString('morning_time', _tod(wake));

    final sleeping = () {
      final s = DateTime.tryParse(prefs.getString('expected_sleep_start') ?? '');
      return s != null && s.isBefore(DateTime.now());
    }();
    final bedAt = bed ?? LocalNotificationService.nextWakeFromPrefs(prefs.getString('bed_time'));
    final wakeAt = wake ?? LocalNotificationService.nextWakeFromPrefs(prefs.getString('morning_time'), after: bedAt);
    if (!sleeping && bedAt != null) {
      await LocalNotificationService.scheduleAllSleepNotifications(bedAt, wakeAt);
    } else if (wakeAt != null) {
      await LocalNotificationService.cancelNotification(4);
      await LocalNotificationService.scheduleMorningAlarm(wakeAt);
    }

    final parts = <String>[
      if (bed != null) trx('🛏️ Bed time ${_hm(bed)} (reminder 5 min before)', '🛏️ ঘুমের সময় ${_hm(bed)} (৫ মিনিট আগে মনে করাব)'),
      if (wakeAt != null && (wake != null || bed != null)) trx('⏰ Alarm ${_when(wakeAt)}', '⏰ অ্যালার্ম ${_when(wakeAt)}'),
    ];
    var msg = parts.join('\n');
    if (bed != null && wakeAt != null) {
      final d = wakeAt.difference(bed);
      msg += _d(trx('\n😴 That\'s ${_mins(d.inMinutes)} of sleep.', '\n😴 মোট ঘুম ${_mins(d.inMinutes)}।'));
      if (d.inMinutes < 6 * 60) msg += trx(' Try to get at least 7 hours.', ' কমপক্ষে ৭ ঘণ্টা ঘুমানোর চেষ্টা করুন।');
    }
    _botSay(msg, actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'sleep_restore', {'bed': oldBed, 'wake': oldWake})]);
  }

  Future<void> _cmdAlarmOff() async {
    await LocalNotificationService.cancelNotification(4);
    final prefs = await SharedPreferences.getInstance();
    final next = LocalNotificationService.nextWakeFromPrefs(prefs.getString('morning_time'));
    _botSay(trx('🔕 The next morning alarm is off. Your wake time stays saved; say _alarm 6am_ to turn it back on.',
        '🔕 পরের সকালের অ্যালার্ম বন্ধ করলাম। ওঠার সময় সেভ থাকল; আবার চালু করতে লিখুন _অ্যালার্ম ৬টা_।'),
        actions: [if (next != null) _act(trx('↩ Turn it back on', '↩ আবার চালু করো'), 'alarm_on', {'at': next.millisecondsSinceEpoch})]);
  }

  Future<void> _cmdSleepNow() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    await prefs.setString('expected_sleep_start', now.toIso8601String());
    await LocalNotificationService.cancelNotification(1);
    await LocalNotificationService.cancelNotification(2);
    final wake = LocalNotificationService.nextWakeFromPrefs(prefs.getString('morning_time'), after: now);
    if (wake != null) await LocalNotificationService.scheduleMorningAlarm(wake);
    _botSay(
      wake == null
          ? trx('🌙 Good night! Sleep started now. No wake time is set — say _alarm 6am_.', '🌙 শুভ রাত্রি! এখন থেকে ঘুম ধরলাম। ওঠার সময় সেট নেই — লিখুন _অ্যালার্ম ৬টা_।')
          : _d(trx('🌙 Good night! Sleep started now. Alarm at ${_when(wake)} (${_mins(wake.difference(now).inMinutes)} of sleep).',
              '🌙 শুভ রাত্রি! এখন থেকে ঘুম ধরলাম। অ্যালার্ম ${_when(wake)} (${_mins(wake.difference(now).inMinutes)} ঘুম)।')),
    );
  }

  Future<void> _cmdSleepWake() async {
    final prefs = await SharedPreferences.getInstance();
    final start = DateTime.tryParse(prefs.getString('expected_sleep_start') ?? '');
    final now = DateTime.now();
    if (start == null || !start.isBefore(now)) {
      _botSay(trx('☀️ Good morning! (No sleep was being tracked.)', '☀️ শুভ সকাল! (ঘুমের হিসাব চালু ছিল না।)'));
      return;
    }
    final d = now.difference(start);
    if (d.inMinutes >= 30 && _me != null) {
      await _me!.collection('sleep_history').add({
        'bedTime': Timestamp.fromDate(start),
        'wakeTime': Timestamp.fromDate(now),
        'durationMinutes': d.inMinutes,
        'timestamp': FieldValue.serverTimestamp(),
      });
    }
    await prefs.remove('expected_sleep_start');
    await prefs.setBool('needs_to_save_sleep_history', false);
    await LocalNotificationService.cancelSleepNotifications();
    try {
      await SoundPlayer.stopAlarm();
    } catch (_) {}
    // আজ রাতের ঘুমের রিমাইন্ডার আবার বসাই
    final bed = LocalNotificationService.nextWakeFromPrefs(prefs.getString('bed_time'));
    if (bed != null) {
      await LocalNotificationService.scheduleAllSleepNotifications(bed, LocalNotificationService.nextWakeFromPrefs(prefs.getString('morning_time'), after: bed));
    }
    _botSay(_d(trx('☀️ Good morning! You slept ${_mins(d.inMinutes)} (${_hm(start)} – ${_hm(now)}). Saved to Sleep history.',
        '☀️ শুভ সকাল! ঘুমিয়েছেন ${_mins(d.inMinutes)} (${_hm(start)} – ${_hm(now)})। ঘুমের ইতিহাসে রাখলাম।')),
        actions: [_act(trx('▶ What now?', '▶ এখন কী পড়ব'), 'what_now')]);
  }

  Future<void> _cmdSleepHistory(int days) async {
    if (_me == null) return;
    final from = DateTime.now().subtract(Duration(days: days));
    final snap = await _me!.collection('sleep_history').where('wakeTime', isGreaterThanOrEqualTo: Timestamp.fromDate(from)).get();
    final rows = snap.docs.map((d) => d.data()).toList()
      ..sort((a, b) => (a['wakeTime'] as Timestamp).compareTo(b['wakeTime'] as Timestamp));
    if (rows.isEmpty) {
      _botSay(trx('😴 No sleep saved in the last $days days. Say _going to sleep_ at night and _I woke up_ in the morning.',
          '😴 গত ${_d('$days')} দিনে কোনো ঘুমের হিসাব নেই। রাতে লিখুন _ঘুমাতে যাচ্ছি_, সকালে _ঘুম থেকে উঠলাম_।'));
      return;
    }
    int mins(Map<String, dynamic> m) =>
        (m['durationMinutes'] as num?)?.toInt() ?? (m['wakeTime'] as Timestamp).toDate().difference((m['bedTime'] as Timestamp).toDate()).inMinutes;
    final total = rows.fold<int>(0, (s, m) => s + mins(m));
    final avg = total ~/ rows.length;
    final b = StringBuffer(_d(trx('😴 **Sleep, last $days days** — average ${_mins(avg)} (${rows.length} nights)',
        '😴 **গত $days দিনের ঘুম** — গড় ${_mins(avg)} (${rows.length} রাত)')));
    for (final m in rows.reversed.take(7)) {
      final w = (m['wakeTime'] as Timestamp).toDate();
      b.write('\n• ${_d(DateFormat('EEE d MMM', _bn ? 'bn' : 'en').format(w))}: ${_mins(mins(m))}');
    }
    if (avg < 7 * 60) b.write(trx('\n\n💡 Below 7 hours on average — try sleeping a bit earlier.', '\n\n💡 গড়ে ৭ ঘণ্টার কম — একটু আগে ঘুমানোর চেষ্টা করুন।'));
    _botSay(b.toString());
  }

  // =============== ৮ শিট ===============
  Future<void> _cmdSheetMode(String mode) async {
    final old = await StudyLogService.sheetMode();
    await StudyLogService.setSheetMode(mode);
    final msg = switch (mode) {
      'off' => trx('📴 Sheets are off. The bot won\'t read or write any Google Sheet, and won\'t bring it up.',
          '📴 শিট বন্ধ। বট কোনো Google Sheet পড়বে-লিখবে না, শিটের কথাও তুলবে না।'),
      'log' => trx('📝 The bot will only add rows to your "${StudyLogService.tabTitle}" page, nothing else in the sheet.',
          '📝 বট শুধু "${StudyLogService.tabTitle}" পাতায় সারি যোগ করবে, শিটের আর কিছু বদলাবে না।'),
      _ => trx('📊 Sheets are on: study logs + updating the matching row (status, time).', '📊 শিট চালু: পড়ার লগ + মিলে যাওয়া সারিতে অবস্থা/সময় লেখা।'),
    };
    final has = (await StudyLogService.linkedSheets()).isNotEmpty;
    _botSay(msg + (mode != 'off' && !has ? trx('\n\nAdd a sheet in **My Study Sheets** to use this.', '\n\nকাজে লাগাতে **My Study Sheets**-এ একটা শিট যোগ করুন।') : ''),
        actions: [
          _act(trx('↩ Undo', '↩ আগের মতো'), 'sheet_mode', {'mode': old}),
          if (mode != 'off' && !has) _act('📂 My Study Sheets', 'open_sheets'),
        ]);
  }

  Future<void> _cmdOpenSheet(String name) async {
    final sheets = await StudyLogService.linkedSheets();
    if (sheets.isEmpty) {
      _botSay(trx('📂 No Google Sheet is added yet.', '📂 এখনো কোনো Google Sheet যোগ করা নেই।'), actions: [_act('📂 My Study Sheets', 'open_sheets')]);
      return;
    }
    final q = BotCommandParser.prep(name);
    final hits = q.isEmpty ? sheets : sheets.where((s) => BotCommandParser.prep(s.name).contains(q) || q.contains(BotCommandParser.prep(s.name))).toList();
    final list = hits.isEmpty ? sheets : hits;
    if (list.length == 1) {
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => SheetViewerScreen(url: list.first.url, title: list.first.name)));
      return;
    }
    _botSay(trx('Which sheet?', 'কোন শিট খুলব?'), actions: [for (final s in list.take(5)) _act('📄 ${s.name}', 'open_sheet_named', {'url': s.url, 'name': s.name})]);
  }

  // =============== ৯ সেটিংস ===============
  Future<void> _cmdSetting(BotCommand c) async {
    final prefs = await SharedPreferences.getInstance();
    switch (c.type) {
      case BotCmd.setLanguage:
        final old = LanguageManager().currentLanguage;
        await LanguageManager().changeLanguage(c.value);
        _botSay(c.value == 'bn' ? '🌐 এখন থেকে অ্যাপ বাংলায়।' : '🌐 The app is in English now.',
            actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_language', {'v': old})]);
      case BotCmd.setTheme:
        final old = ThemeManager().currentTheme.name;
        await ThemeManager().setTheme(AppThemeType.values.byName(c.value));
        _botSay(trx('🎨 Theme changed.', '🎨 থিম বদলালাম।'), actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_theme', {'v': old})]);
      case BotCmd.textSize:
        final old = ThemeManager().textScale;
        final v = c.value == 'normal' ? 1.0 : (old + (c.value == 'bigger' ? 0.1 : -0.1)).clamp(0.85, 1.3);
        await ThemeManager().setTextScale(v);
        _botSay(_d(trx('🔠 Text size: ${(v * 100).round()}%', '🔠 লেখার আকার: ${(v * 100).round()}%')),
            actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_text', {'v': old})]);
      case BotCmd.nightlySummary:
        final (oh, om) = await NightlySummaryService.getTime();
        final oldOn = await NightlySummaryService.isEnabled();
        if (c.at != null) {
          await NightlySummaryService.setEnabled(true);
          await NightlySummaryService.setTime(c.at!.hour, c.at!.minute);
          _botSay(trx('🌙 Nightly summary at ${_hm(c.at!)}.', '🌙 রাতের সারাংশ আসবে ${_hm(c.at!)}-এ।'),
              actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_summary', {'h': oh, 'm': om, 'on': oldOn})]);
        } else {
          await NightlySummaryService.setEnabled(c.flag);
          _botSay(c.flag ? trx('🌙 Nightly summary is on.', '🌙 রাতের সারাংশ চালু।') : trx('🌙 Nightly summary is off.', '🌙 রাতের সারাংশ বন্ধ।'),
              actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_summary', {'h': oh, 'm': om, 'on': oldOn})]);
        }
      case BotCmd.focusScreen:
        final old = prefs.getString(AppEntry.focusModePrefKey) ?? 'auto';
        await prefs.setString(AppEntry.focusModePrefKey, c.value);
        final label = switch (c.value) {
          'off' => trx('off', 'বন্ধ'),
          'manual' => trx('wait for the button', 'বাটন চাপলে যাবে'),
          _ => trx('goes on by itself after 3 s', '৩ সেকেন্ড পরে নিজে যাবে'),
        };
        _botSay(trx('🎯 Focus screen at startup: $label.', '🎯 শুরুর ফোকাস স্ক্রিন: $label।'),
            actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_focus', {'v': old})]);
      case BotCmd.sound:
      case BotCmd.vibration:
        final key = c.type == BotCmd.sound ? 'soundEnabled' : 'vibrationEnabled';
        final old = prefs.getBool(key) ?? true;
        await _setNotifFlag(key, c.flag);
        final what = c.type == BotCmd.sound ? trx('Notification/alarm sound', 'নোটিফিকেশন/অ্যালার্মের শব্দ') : trx('Vibration', 'ভাইব্রেশন');
        _botSay('${c.flag ? '🔊' : '🔇'} $what ${c.flag ? trx('on', 'চালু') : trx('off', 'বন্ধ')}.',
            actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'set_flag', {'k': key, 'v': old})]);
      default:
        break;
    }
  }

  Future<void> _setNotifFlag(String key, bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, v);
    try {
      await _me?.set({
        'notificationSettings': {key: v}
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  // =============== ১০ নামাজ, অভিধান, খবর ===============
  static const _prayerBn = {'Fajr': 'ফজর', 'Dhuhr': 'যোহর', 'Asr': 'আসর', 'Maghrib': 'মাগরিব', 'Isha': 'এশা'};

  Future<Map<String, String>> _prayerTimes() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/prayer_times_cache.json');
      if (await f.exists()) {
        final data = json.decode(await f.readAsString()) as Map<String, dynamic>;
        final age = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch((data['timestamp'] as num?)?.toInt() ?? 0));
        final cached = Map<String, String>.from(data['timings'] as Map);
        if (age.inHours < 20) return cached;
        final lat = (data['lat'] as num?)?.toDouble(), lng = (data['lng'] as num?)?.toDouble();
        if (lat != null && lng != null) return await IslamicService.fetchPrayerTimes(lat, lng);
        return cached;
      }
    } catch (e) {
      debugPrint('Prayer cache: $e');
    }
    return IslamicService.fetchPrayerTimes(23.8103, 90.4125); // ঢাকা
  }

  DateTime? _prayerAt(Map<String, String> t, String key, {int dayOffset = 0}) {
    final parts = (t[key] ?? '').split(' ').first.split(':');
    if (parts.length < 2) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + dayOffset, int.parse(parts[0]), int.parse(parts[1]));
  }

  String _prayerName(String key) {
    if (key == 'Dhuhr' && DateTime.now().weekday == DateTime.friday) return trx('Jumu\'ah', 'জুমা');
    return _bn ? _prayerBn[key]! : key;
  }

  Future<void> _cmdNextPrayer(String which) async {
    final t = await _prayerTimes();
    final now = DateTime.now();
    String? next;
    for (final k in _prayerBn.keys) {
      final at = _prayerAt(t, k);
      if (at != null && at.isAfter(now)) {
        next = k;
        break;
      }
    }
    final focus = which.isNotEmpty ? which : (next ?? 'Fajr');
    var at = _prayerAt(t, focus);
    if (at != null && !at.isAfter(now)) at = _prayerAt(t, focus, dayOffset: 1);
    final b = StringBuffer();
    if (at != null) {
      b.write(_d(trx('🕌 **${_prayerName(focus)}**: ${_when(at)} (in ${_mins(at.difference(now).inMinutes)})',
          '🕌 **${_prayerName(focus)}**: ${_when(at)} (আর ${_mins(at.difference(now).inMinutes)})')));
    }
    b.write(trx('\n\nToday:', '\n\nআজকের সময়:'));
    for (final k in _prayerBn.keys) {
      final a = _prayerAt(t, k);
      if (a != null) b.write('\n• ${_prayerName(k)}: ${_hm(a)}${k == next ? ' ◀' : ''}');
    }
    _botSay(b.toString(), actions: [
      if (at != null) _act(trx('⏰ Remind me 10 min before', '⏰ ১০ মিনিট আগে মনে করাও'), 'prayer_remind', {'k': focus, 'n': 10}),
    ]);
  }

  Future<void> _cmdPrayerReminder(String which, int before) async {
    final t = await _prayerTimes();
    final now = DateTime.now();
    var key = which;
    if (key.isEmpty) {
      key = _prayerBn.keys.firstWhere((k) => (_prayerAt(t, k) ?? now).isAfter(now), orElse: () => 'Fajr');
    }
    final mins = before > 0 ? before : 10;
    var at = _prayerAt(t, key);
    if (at == null) {
      _botSay(trx('⚠️ Prayer times are not available. Open Islamic Life once.', '⚠️ নামাজের সময় পাওয়া যায়নি। একবার Islamic Life খুলুন।'));
      return;
    }
    if (!at.subtract(Duration(minutes: mins)).isAfter(now)) at = _prayerAt(t, key, dayOffset: 1)!;
    final remindAt = at.subtract(Duration(minutes: mins));
    final r = await ReminderService.add(remindAt, trx('🕌 ${_prayerName(key)} at ${_hm(at)}', '🕌 ${_prayerName(key)} ${_hm(at)}-এ'),
        title: trx('🕌 Prayer time soon', '🕌 নামাজের সময় হয়ে আসছে'));
    _botSay(_d(trx('⏰ I\'ll remind you ${_mins(mins)} before ${_prayerName(key)}: ${_when(remindAt)}.', '⏰ ${_prayerName(key)}-এর ${_mins(mins)} আগে মনে করাব: ${_when(remindAt)}।')),
        actions: [_act(trx('↩ Cancel', '↩ বাতিল'), 'rem_cancel', {'id': r.id})]);
  }

  Future<void> _cmdDictionary(String word) async {
    String? key;
    try {
      key = (await _me?.get())?.data()?['geminiApiKey'] as String?;
    } catch (_) {}
    final r = await AIService.searchDictionaryWord(word, key);
    final b = StringBuffer('📖 **${r['word'] ?? word}**');
    if ((r['pronunciation'] ?? '').toString().isNotEmpty) b.write(' (${r['pronunciation']})');
    if ((r['partOfSpeech'] ?? '').toString().isNotEmpty) b.write(' · _${r['partOfSpeech']}_');
    if ((r['bengaliMeaning'] ?? '').toString().isNotEmpty) b.write('\n\n🇧🇩 **${r['bengaliMeaning']}**');
    if ((r['definition'] ?? '').toString().isNotEmpty) b.write('\n\n${r['definition']}');
    if ((r['example'] ?? '').toString().isNotEmpty) b.write('\n\n💬 _${r['example']}_');
    final syn = (r['synonyms'] as List?)?.cast<Object>() ?? const [];
    if (syn.isNotEmpty) b.write('\n\n🔁 ${syn.take(5).join(', ')}');
    _botSay(b.toString());
  }

  Future<void> _cmdNews() async {
    const feeds = [
      ('প্রথম আলো', 'https://www.prothomalo.com/feed'),
      ('BBC', 'http://feeds.bbci.co.uk/news/world/rss.xml'),
    ];
    final b = StringBuffer(trx('📰 **Today\'s headlines**', '📰 **আজকের শিরোনাম**'));
    final links = <Map<String, dynamic>>[];
    for (final (name, url) in feeds) {
      try {
        final res = await http.get(Uri.parse(url), headers: {'User-Agent': 'Mozilla/5.0'}).timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) continue;
        final doc = XmlDocument.parse(utf8.decode(res.bodyBytes, allowMalformed: true));
        final items = doc.findAllElements('item').take(4).toList();
        if (items.isEmpty) continue;
        b.write('\n\n**$name**');
        for (final it in items) {
          final title = it.findElements('title').firstOrNull?.innerText.trim() ?? '';
          final link = it.findElements('link').firstOrNull?.innerText.trim() ?? '';
          b.write('\n• $title');
          if (links.length < 4 && link.isNotEmpty) {
            links.add(_act('🔗 ${title.length > 22 ? '${title.substring(0, 22)}…' : title}', 'open_url', {'url': link}));
          }
        }
      } catch (e) {
        debugPrint('News $name: $e');
      }
    }
    if (links.isEmpty && !b.toString().contains('•')) {
      _botSay(trx('⚠️ Couldn\'t load the news (internet?).', '⚠️ খবর আনা গেল না (ইন্টারনেট?)।'));
      return;
    }
    _botSay(b.toString(), actions: links);
  }

  // =============== ১২ সোশ্যাল ===============
  Future<List<(String, String)>> _friends() async {
    final snap = await _me!.collection('friends').where('status', isEqualTo: 'accepted').get();
    final out = <(String, String)>[];
    for (final d in snap.docs) {
      final p = await UserProfileCache.get(d.id);
      out.add((d.id, (p['displayName'] ?? 'Study Buddy').toString()));
    }
    return out;
  }

  String _chatIdWith(String other) {
    final me = FirebaseAuth.instance.currentUser!.uid;
    return me.compareTo(other) > 0 ? '${other}_$me' : '${me}_$other';
  }

  Future<void> _cmdSendMessage(String name, String text) async {
    if (_me == null) return;
    final friends = await _friends();
    final q = BotCommandParser.prep(name);
    final hits = friends.where((f) {
      final n = BotCommandParser.prep(f.$2);
      return n.contains(q) || q.contains(n.split(' ').first);
    }).toList();
    if (hits.isEmpty) {
      _botSay(trx('🔍 "$name" is not in your friends list.', '🔍 আপনার ফ্রেন্ড তালিকায় "$name" পাইনি।'),
          actions: [if (friends.isNotEmpty) for (final f in friends.take(4)) _act('👤 ${f.$2}', 'msg_preview', {'id': f.$1, 'name': f.$2, 'text': text})]);
      return;
    }
    if (hits.length > 1) {
      _botSay(trx('Which friend?', 'কোন ফ্রেন্ড?'), actions: [for (final f in hits.take(5)) _act('👤 ${f.$2}', 'msg_preview', {'id': f.$1, 'name': f.$2, 'text': text})]);
      return;
    }
    _msgPreview(hits.first.$1, hits.first.$2, text);
  }

  void _msgPreview(String id, String name, String text) {
    _botSay(trx('✉️ Send to **$name**?\n\n"$text"', '✉️ **$name**-কে পাঠাব?\n\n"$text"'), actions: [
      _act(trx('✉️ Send', '✉️ পাঠাও'), 'msg_send', {'id': id, 'name': name, 'text': text}),
      _act(trx('✏️ Change', '✏️ বদলাই'), 'fill', {'text': trx('message $name: $text', '$nameকে লিখো: $text')}),
    ]);
  }

  Future<void> _sendChat(String other, String text) async {
    final u = FirebaseAuth.instance.currentUser!;
    final chatRef = FirebaseFirestore.instance.collection('chats').doc(_chatIdWith(other));
    final doc = await chatRef.get();
    if (!doc.exists) {
      await chatRef.set({
        'participants': [u.uid, other],
        'isGroup': false,
        'createdAt': FieldValue.serverTimestamp(),
        'unreadCount': {u.uid: 0, other: 0},
      });
    }
    await chatRef.collection('messages').add({
      'senderId': u.uid,
      'senderName': u.displayName ?? 'User',
      'content': text,
      'type': 'text',
      'timestamp': FieldValue.serverTimestamp(),
    });
    await chatRef.update({
      'lastMessage': text,
      'lastMessageTimestamp': FieldValue.serverTimestamp(),
      'unreadCount.$other': FieldValue.increment(1),
    });
  }

  Future<void> _cmdRank(bool week) async {
    final mine = (await _me!.get()).data() ?? {};
    final users = FirebaseFirestore.instance.collection('users');
    if (week) {
      final wk = GamificationService.currentWeekKey();
      final my = mine['weeklyXpWeek'] == wk ? ((mine['weeklyXp'] as num?)?.toInt() ?? 0) : 0;
      final ahead = (await users.where('weeklyXpWeek', isEqualTo: wk).where('weeklyXp', isGreaterThan: my).count().get()).count ?? 0;
      _botSay(_d(trx('🏆 This week you are **#${ahead + 1}** with $my XP.', '🏆 এই সপ্তাহে আপনি **${ahead + 1} নম্বরে**, $my XP।')),
          actions: [_act(trx('All time', 'সব সময়ের'), 'rank', {'week': false})]);
    } else {
      final my = (mine['totalXP'] as num?)?.toInt() ?? 0;
      final ahead = (await users.where('totalXP', isGreaterThan: my).count().get()).count ?? 0;
      _botSay(_d(trx('🏆 All time you are **#${ahead + 1}** with $my XP.', '🏆 সব মিলিয়ে আপনি **${ahead + 1} নম্বরে**, $my XP।')),
          actions: [_act(trx('This week', 'এই সপ্তাহের'), 'rank', {'week': true})]);
    }
  }

  Future<void> _cmdUnread() async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final snap = await FirebaseFirestore.instance.collection('chats').where('participants', arrayContains: uid).get();
    final rows = <(String, String, int, Map<String, dynamic>)>[];
    for (final d in snap.docs) {
      final m = d.data();
      final n = ((m['unreadCount'] as Map?)?[uid] as num?)?.toInt() ?? 0;
      if (n <= 0) continue;
      String name;
      if (m['isGroup'] == true) {
        name = (m['groupName'] ?? 'Group').toString();
      } else {
        final other = List<String>.from(m['participants'] ?? []).firstWhere((p) => p != uid, orElse: () => '');
        name = ((await UserProfileCache.get(other))['displayName'] ?? 'Study Buddy').toString();
        m['_other'] = other;
      }
      rows.add((d.id, name, n, m));
    }
    if (rows.isEmpty) {
      _botSay(trx('📭 No new messages.', '📭 নতুন কোনো মেসেজ নেই।'));
      return;
    }
    final b = StringBuffer(trx('💬 **New messages**', '💬 **নতুন মেসেজ**'));
    for (final r in rows) {
      b.write(_d('\n• ${r.$2}: ${r.$3}${trx('', 'টা')} — ${(r.$4['lastMessage'] ?? '').toString()}'));
    }
    _botSay(b.toString(), actions: [
      for (final r in rows.take(4))
        _act('💬 ${r.$2}', 'open_chat', {'id': r.$1, 'name': r.$2, 'other': r.$4['_other'], 'group': r.$4['isGroup'] == true}),
    ]);
  }

  Future<void> _cmdFriendRequests() async {
    final snap = await _me!.collection('friends').where('status', isEqualTo: 'pending').get();
    if (snap.docs.isEmpty) {
      _botSay(trx('📭 No friend requests.', '📭 কোনো ফ্রেন্ড রিকোয়েস্ট নেই।'));
      return;
    }
    final people = <(String, String)>[];
    for (final d in snap.docs) {
      people.add((d.id, ((await UserProfileCache.get(d.id))['displayName'] ?? 'Study Buddy').toString()));
    }
    _botSay(_d(trx('👥 ${people.length} friend request(s): ${people.map((p) => p.$2).join(', ')}', '👥 ${people.length}টা ফ্রেন্ড রিকোয়েস্ট: ${people.map((p) => p.$2).join(', ')}')),
        actions: [for (final p in people.take(4)) _act(trx('✅ Accept ${p.$2}', '✅ ${p.$2}-কে গ্রহণ'), 'accept_friend', {'id': p.$1, 'name': p.$2})]);
  }

  // =============== বাটন ===============
  Future<void> _runAppControlAction(String type, Map<String, dynamic> data) async {
    try {
      switch (type) {
        case 'rem_cancel':
          await ReminderService.cancel(data['id'] as int);
          _botSay(trx('✖ Reminder cancelled.', '✖ রিমাইন্ডার বাতিল করলাম।'));
        case 'add_start':
          final (task, day) = await RoutineAssistant.addFromText(data['raw'] as String);
          await RoutineAssistant.start(day, task);
          _botSay(trx('▶ Added and started **${_name(task)}** (${_range(task)}).', '▶ **${_name(task)}** যোগ করে শুরু করলাম (${_range(task)})।'),
              actions: [_act(trx('✓ Done', '✓ শেষ করেছি'), 'complete', _taskData(day, task))]);
        case 'weekly_undo_add':
          for (final e in (data['ids'] as Map).entries) {
            await _weeklyCol(int.parse(e.key as String)).doc(e.value as String).delete();
          }
          _botSay(trx('↩ Removed from the weekly routine.', '↩ সাপ্তাহিক রুটিন থেকে সরিয়ে দিলাম।'));
        case 'weekly_restore':
          for (final it in (data['items'] as List)) {
            final m = Map<String, dynamic>.from(it as Map);
            await _weeklyCol(m['d'] as int).doc(m['id'] as String).set(_fromJsonSafe(Map<String, dynamic>.from(m['data'] as Map)));
          }
          _botSay(trx('↩ Restored in the weekly routine.', '↩ সাপ্তাহিক রুটিনে ফেরত আনলাম।'));
        case 'carry_today':
          final today = RoutineAssistant.dayOf(DateTime.now());
          var n = 0;
          for (final it in (data['items'] as List)) {
            final m = Map<String, dynamic>.from(it as Map);
            final from = DateTime.fromMillisecondsSinceEpoch(m['day'] as int);
            final t = RoutineAssistant.taskFromJson(Map<String, dynamic>.from(m['task'] as Map));
            await RoutineAssistant.moveToDay(from, t, today.difference(from).inDays);
            n++;
          }
          _botSay(_d(trx('📥 Brought $n task(s) to today, same times.', '📥 $nটা টাস্ক আজকে একই সময়ে আনলাম।')), actions: [_act(trx('▶ What now?', '▶ এখন কী পড়ব'), 'what_now')]);
        case 'sleep_restore':
          final prefs = await SharedPreferences.getInstance();
          for (final k in ['bed', 'wake']) {
            final v = data[k] as String?;
            final key = k == 'bed' ? 'bed_time' : 'morning_time';
            if (v == null) {
              await prefs.remove(key);
            } else {
              await prefs.setString(key, v);
            }
          }
          final bed = LocalNotificationService.nextWakeFromPrefs(prefs.getString('bed_time'));
          if (bed != null) {
            await LocalNotificationService.scheduleAllSleepNotifications(bed, LocalNotificationService.nextWakeFromPrefs(prefs.getString('morning_time'), after: bed));
          } else {
            await LocalNotificationService.cancelSleepNotifications();
          }
          _botSay(trx('↩ Sleep times restored.', '↩ ঘুমের সময় আগের মতো করলাম।'));
        case 'alarm_on':
          await LocalNotificationService.scheduleMorningAlarm(DateTime.fromMillisecondsSinceEpoch(data['at'] as int));
          _botSay(trx('⏰ Alarm back on.', '⏰ অ্যালার্ম আবার চালু।'));
        case 'sheet_mode':
          await StudyLogService.setSheetMode(data['mode'] as String);
          _botSay(trx('↩ Sheet setting restored.', '↩ শিটের সেটিং আগের মতো।'));
        case 'open_sheet_named':
          if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => SheetViewerScreen(url: data['url'] as String, title: data['name'] as String)));
        case 'set_language':
          await LanguageManager().changeLanguage(data['v'] as String);
          _botSay(trx('↩ Language restored.', '↩ ভাষা আগের মতো।'));
        case 'set_theme':
          await ThemeManager().setTheme(AppThemeType.values.byName(data['v'] as String));
          _botSay(trx('↩ Theme restored.', '↩ থিম আগের মতো।'));
        case 'set_text':
          await ThemeManager().setTextScale((data['v'] as num).toDouble());
          _botSay(trx('↩ Text size restored.', '↩ লেখার আকার আগের মতো।'));
        case 'set_summary':
          await NightlySummaryService.setTime(data['h'] as int, data['m'] as int);
          await NightlySummaryService.setEnabled(data['on'] as bool);
          _botSay(trx('↩ Nightly summary restored.', '↩ রাতের সারাংশ আগের মতো।'));
        case 'set_focus':
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(AppEntry.focusModePrefKey, data['v'] as String);
          _botSay(trx('↩ Restored.', '↩ আগের মতো করলাম।'));
        case 'set_flag':
          await _setNotifFlag(data['k'] as String, data['v'] as bool);
          _botSay(trx('↩ Restored.', '↩ আগের মতো করলাম।'));
        case 'prayer_remind':
          await _cmdPrayerReminder(data['k'] as String, data['n'] as int);
        case 'open_url':
          await launchUrl(Uri.parse(data['url'] as String), mode: LaunchMode.externalApplication);
        case 'msg_preview':
          _msgPreview(data['id'] as String, data['name'] as String, data['text'] as String);
        case 'msg_send':
          await _sendChat(data['id'] as String, data['text'] as String);
          _botSay(trx('✅ Sent to **${data['name']}**.', '✅ **${data['name']}**-কে পাঠালাম।'),
              actions: [_act(trx('💬 Open chat', '💬 চ্যাট খুলুন'), 'open_chat', {'id': _chatIdWith(data['id'] as String), 'name': data['name'], 'other': data['id'], 'group': false})]);
        case 'open_chat':
          if (!mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ChatScreen(
                chatId: data['id'] as String,
                chatName: data['name'] as String,
                receiverId: data['group'] == true ? null : data['other'] as String?,
                isGroupChat: data['group'] == true,
              ),
            ),
          );
        case 'rank':
          await _cmdRank(data['week'] == true);
        case 'accept_friend':
          final uid = FirebaseAuth.instance.currentUser!.uid;
          final other = data['id'] as String;
          await _me!.collection('friends').doc(other).update({'status': 'accepted'});
          await FirebaseFirestore.instance.collection('users').doc(other).collection('friends').doc(uid).update({'status': 'accepted'});
          _botSay(trx('🤝 You and **${data['name']}** are friends now.', '🤝 **${data['name']}** এখন আপনার ফ্রেন্ড।'));
        case 'forum_post':
          final u = FirebaseAuth.instance.currentUser!;
          final friendsOnly = data['friends'] == true;
          final allowed = <String>[u.uid];
          if (friendsOnly) allowed.addAll((await _friends()).map((f) => f.$1));
          if (friendsOnly && allowed.length == 1) {
            _botSay(trx('You have no friends added yet, so I didn\'t post it.', 'এখনো কোনো ফ্রেন্ড নেই, তাই পোস্ট করিনি।'));
            return;
          }
          final text = (data['text'] as String).trim();
          await FirebaseFirestore.instance.collection('forum_posts').add({
            'title': text.length > 150 ? '${text.substring(0, 147)}…' : text,
            'body': text.length > 150 ? text : '',
            'subject': 'অন্যান্য',
            'authorId': u.uid,
            'authorName': u.displayName ?? 'Study Buddy',
            'createdAt': FieldValue.serverTimestamp(),
            'answerCount': 0,
            'solved': false,
            'visibility': friendsOnly ? 'friends' : 'public',
            'allowedUids': friendsOnly ? allowed : <String>[],
          });
          _botSay(friendsOnly ? trx('👥 Posted for your friends.', '👥 ফ্রেন্ডদের জন্য পোস্ট করলাম।') : trx('🌐 Posted in the forum.', '🌐 ফোরামে পোস্ট করলাম।'));
      }
    } catch (e) {
      _botSay(trx('⚠️ Could not do that: $e', '⚠️ কাজটা করা গেল না: $e'));
    }
  }
}
