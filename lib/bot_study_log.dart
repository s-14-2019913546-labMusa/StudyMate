part of 'bot_chat_screen.dart';

/// বটের পড়ার লগ আর Google Sheet: "২ ঘণ্টা ইংরেজি পড়লাম - শেষ", "ইংরেজি শেষ",
/// "শিট থেকে কালকের রুটিন বসাও", "আজ কত পড়লাম", "লগ শিট বদলাও"।
extension _StudyLogBot on _BotChatScreenState {
  String _logLine(StudyLogEntry e) {
    final b = StringBuffer('• ${trx('Subject', 'বিষয়')}: **${e.subject}**');
    if (e.topic.isNotEmpty) b.write(' · ${trx('Topic', 'টপিক')}: ${e.topic}');
    b.write('\n• ${trx('Time', 'সময়')}: ${_mins(e.minutes)} (${_clock(e.start)} – ${_clock(e.end)}');
    final day = RoutineAssistant.dayOf(e.start);
    if (RoutineAssistant.dayId(day) != RoutineAssistant.dayId(DateTime.now())) b.write(', ${_dayLabel(day)}');
    b.write(')\n• ${trx('Status', 'অবস্থা')}: ${e.status}');
    return b.toString();
  }

  String _editLine(SheetEditResult r) {
    final parts = <String>[];
    for (final c in r.newValues.keys) {
      final h = (r.headers[c] ?? '').trim();
      final old = (r.oldValues[c] ?? '').trim();
      final now = r.newValues[c]!;
      parts.add(old.isEmpty || old == now ? '$h → $now' : '$h: $old → $now');
    }
    final where = '${r.match.tab.replaceAll('_', ' ')} › ${r.match.label.length > 50 ? '${r.match.label.substring(0, 50)}…' : r.match.label}';
    return trx('✏️ Sheet **${r.match.sheetName}** ($where, row ${r.match.row}): ${parts.join(', ')}',
        '✏️ শিট **${r.match.sheetName}** ($where, সারি ${_d('${r.match.row}')}): ${parts.join(', ')}');
  }

  Future<void> _handleStudyLog(StudyLogEntry e) async {
    if (FirebaseAuth.instance.currentUser == null) {
      _botSay(trx('⚠️ Please log in first.', '⚠️ আগে লগইন করুন।'));
      return;
    }
    try {
      final r = await StudyLogService.save(e);
      final b = StringBuffer(trx('📝 **Study log saved**\n', '📝 **পড়ার লগ রাখলাম**\n'));
      b.write(_logLine(e));
      final day = RoutineAssistant.dayOf(e.start);
      if (r.before != null) {
        b.write(r.completedExisting
            ? trx('\n\n✅ Marked **${_name(r.before!)}** in your routine as done (+10 XP).', '\n\n✅ রুটিনের **${_name(r.before!)}** শেষ হিসেবে দাগালাম (+১০ XP)।')
            : trx('\n\n⏸ Added the time to **${_name(r.before!)}** in your routine.', '\n\n⏸ রুটিনের **${_name(r.before!)}**-এ সময় যোগ করলাম।'));
      } else {
        b.write(trx('\n\n➕ It wasn\'t in the routine, so I added it as a finished session.', '\n\n➕ রুটিনে ছিল না, তাই শেষ-হওয়া পড়া হিসেবে রুটিনে যোগ করলাম।'));
      }
      if (r.sheet == SheetWrite.written && r.sheetRow != null) {
        b.write(trx('\n📊 Written to **${r.sheetName ?? 'sheet'}** → "${StudyLogService.tabTitle}", row ${r.sheetRow!.row}.',
            '\n📊 শিট **${r.sheetName ?? ''}** → "${StudyLogService.tabTitle}" পাতার ${_d('${r.sheetRow!.row}')} নম্বর সারিতে লিখলাম।'));
      }
      if (r.sheetEdit != null) b.write('\n${_editLine(r.sheetEdit!)}');
      if (r.goalMinutes > 0) {
        b.write(trx('\n\n⏱ Today: ${_mins(r.todayMinutes)} of ${_mins(r.goalMinutes)}', '\n\n⏱ আজ মোট: ${_mins(r.todayMinutes)} / লক্ষ্য ${_mins(r.goalMinutes)}'));
        if (r.todayMinutes >= r.goalMinutes) b.write(' 🎉');
      }
      _botSay(b.toString(), actions: [
        _act(trx('↩ Undo', '↩ বাতিল'), 'log_undo', {
          'day': day.millisecondsSinceEpoch,
          'taskId': r.task.id,
          if (r.before != null) 'before': RoutineAssistant.taskToJson(r.before!),
          'logDocId': r.logDocId,
          if (r.sheetRow != null) 'sheetRow': r.sheetRow!.toJson(),
          if (r.sheetEdit != null) 'edit': r.sheetEdit!.toJson(),
          'entry': e.toJson(),
        }),
        if (r.sheetRow != null) _act(trx('📄 Open sheet', '📄 শিট দেখুন'), 'open_sheet', {'url': r.sheetRow!.url}),
      ]);

      // শিট নিয়ে আলাদা প্রশ্ন (যাতে উপরের "বাতিল" বাটন থাকে)
      await _askAboutSheet(r.sheet, e);
      if (r.sheetChoices.isNotEmpty) _askWhichRow(r.sheetChoices, e.status, e.minutes, e.end);
      if (r.needsStatusColumn != null) _askAddStatusColumn(r.needsStatusColumn!, e.status, e.minutes, e.end);
    } catch (err) {
      _botSay(trx('⚠️ Could not save the log: $err', '⚠️ লগ রাখা গেল না: $err'));
    }
  }

  Future<void> _askAboutSheet(SheetWrite w, StudyLogEntry e) async {
    switch (w) {
      case SheetWrite.noSheetChosen:
        // শিট না থাকলে শিটের কথাই না; থাকলে কোনটায় লগ রাখব — একবারই জিজ্ঞেস
        final sheets = await StudyLogService.linkedSheets();
        if (sheets.isEmpty) return;
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getBool('study_log_sheet_asked') ?? false) return;
        await prefs.setBool('study_log_sheet_asked', true);
        _botSay(
          trx('📊 Which Google Sheet should I keep your study log in? I\'ll add a "${StudyLogService.tabTitle}" page there.',
              '📊 পড়ার লগ কোন Google Sheet-এ রাখব? সেখানে "${StudyLogService.tabTitle}" নামে একটা পাতা খুলে নেব।'),
          actions: [
            for (final s in sheets.take(4)) _act('📄 ${s.name}', 'log_set_sheet', {'url': s.url, 'entry': e.toJson()}),
            _act(trx('Only in the app', 'শুধু অ্যাপে রাখো'), 'log_sheet_none'),
          ],
        );
      case SheetWrite.notConnected:
        _botSay(
          trx('🔗 To write in your Google Sheet I need your Google account once.', '🔗 Google Sheet-এ লিখতে একবার Google অ্যাকাউন্ট সংযোগ লাগবে।'),
          actions: [_act(trx('🔗 Connect Google', '🔗 Google সংযোগ'), 'sheets_connect', {'entry': e.toJson()})],
        );
      case SheetWrite.noPermission:
        _botSay(trx('⚠️ This Google account can\'t edit the log sheet. Share it with this account as Editor, or say "change log sheet".',
            '⚠️ এই Google অ্যাকাউন্টে লগ শিটে লেখার অনুমতি নেই। শিটটা এই অ্যাকাউন্টে Editor হিসেবে শেয়ার করুন, অথবা লিখুন "লগ শিট বদলাও"।'));
      case SheetWrite.failed:
        _botSay(
          trx('⚠️ Couldn\'t write to the sheet (internet?). It\'s saved in the app.', '⚠️ শিটে লেখা গেল না (ইন্টারনেট?)। অ্যাপে রাখা আছে।'),
          actions: [_act(trx('🔁 Try again', '🔁 আবার চেষ্টা'), 'log_retry_sheet', {'entry': e.toJson()})],
        );
      case SheetWrite.written:
      case SheetWrite.sheetOff:
        break;
    }
  }

  void _askAddStatusColumn(SheetRowMatch m, String status, int minutes, DateTime when) {
    _botSay(
      trx('🧩 In **${m.sheetName}** (${m.tab.replaceAll('_', ' ')}) I found **${m.label}**, but that table has no "Status" column. Add one?',
          '🧩 শিট **${m.sheetName}**-এ (${m.tab.replaceAll('_', ' ')}) **${m.label}** পেয়েছি, কিন্তু টেবিলে "অবস্থা" কলাম নেই। যোগ করব?'),
      actions: [
        _act(trx('➕ Add "Status" column', '➕ "অবস্থা" কলাম যোগ করো'), 'sheet_add_status_col',
            {'match': m.toJson(), 'status': status, 'minutes': minutes, 'when': when.millisecondsSinceEpoch}),
        _act(trx('No, leave the sheet', 'না, শিট যেমন আছে'), 'noop'),
      ],
    );
  }

  void _askWhichRow(List<SheetRowMatch> choices, String status, int minutes, DateTime when) {
    _botSay(
      trx('🔍 Several rows in your sheet match. Which one should I update?', '🔍 শিটে কয়েকটা সারি মিলেছে। কোনটা বদলাব?'),
      actions: [
        for (final m in choices.take(5))
          _act('${m.tab.replaceAll('_', ' ')} › ${m.label.length > 38 ? '${m.label.substring(0, 38)}…' : m.label}', 'sheet_pick_row',
              {'match': m.toJson(), 'status': status, 'minutes': minutes, 'when': when.millisecondsSinceEpoch}),
      ],
    );
  }

  // ---------------- শিটের আদেশ ----------------
  Future<void> _handleSheetCommand(SheetCommand c) async {
    if (FirebaseAuth.instance.currentUser == null) {
      _botSay(trx('⚠️ Please log in first.', '⚠️ আগে লগইন করুন।'));
      return;
    }
    try {
      switch (c.type) {
        case SheetCommandType.routineFromSheet:
          await _sheetRoutine(c.dayOffset, c.days);
        case SheetCommandType.markInSheet:
          await _markDone(c.subject, c.status);
        case SheetCommandType.chooseLogSheet:
          await _chooseLogSheet();
        case SheetCommandType.todayLog:
          await _todayLog();
      }
    } on NoSheetLinked {
      _botSay(trx('📂 No Google Sheet is linked yet. Add one in **My Study Sheets**.', '📂 এখনো কোনো Google Sheet যোগ করা নেই। **My Study Sheets**-এ যোগ করুন।'),
          actions: [_act('📂 My Study Sheets', 'open_sheets')]);
    } on SheetsEditException catch (err) {
      if (err.kind == SheetsEditError.notConnected) {
        _botSay(trx('🔗 Connect your Google account once so I can read and write your sheet.', '🔗 শিট পড়তে-লিখতে একবার Google অ্যাকাউন্ট সংযোগ করুন।'),
            actions: [_act(trx('🔗 Connect Google', '🔗 Google সংযোগ'), 'sheets_connect')]);
      } else if (err.kind == SheetsEditError.noPermission) {
        _botSay(trx('⚠️ This Google account can\'t edit that sheet.', '⚠️ এই Google অ্যাকাউন্টে শিটটা এডিট করার অনুমতি নেই।'));
      } else {
        _botSay(trx('⚠️ Google Sheets error: ${err.detail ?? ''}', '⚠️ Google Sheets-এ সমস্যা: ${err.detail ?? ''}'));
      }
    } catch (err) {
      _botSay(trx('⚠️ Could not do that: $err', '⚠️ কাজটা করা গেল না: $err'));
    }
  }

  Future<void> _sheetRoutine(int offset, int days) async {
    final from = RoutineAssistant.dayOf(DateTime.now()).add(Duration(days: offset));
    final res = await SheetRoutineBridge.importDays(from, days);
    final label = days > 1 ? trx('the next $days days', 'পরের ${_d('$days')} দিন') : _dayLabel(from);
    if (res.isEmpty) {
      _botSay(trx('🔍 Your sheets have no routine rows for $label. (The sheet needs a "Date" column with that date.)',
          '🔍 শিটে $label-এর কোনো রুটিন সারি পাইনি। (শিটে "তারিখ" কলামে ওই তারিখ থাকতে হবে।)'));
      return;
    }
    final keys = res.keys.toList()..sort();
    final lines = keys.map((d) => '• ${_dayLabel(d)} (${_d(DateFormat('d MMM').format(d))}): ${_d('${res[d]}')}${trx(' rows', 'টা')}').join('\n');
    _botSay(
      trx('📥 Put your sheet routine into the app for $label:\n$lines\n\nSame tasks are not added twice.',
          '📥 শিট থেকে $label-এর রুটিন অ্যাপে বসালাম:\n$lines\n\nএকই টাস্ক দুবার আসে না।'),
      actions: [
        if (offset == 0) _act(trx('▶ What now?', '▶ এখন কী পড়ব'), 'what_now') else _act(trx('🌙 See tomorrow', '🌙 কালকের প্ল্যান'), 'plan_tomorrow'),
      ],
    );
  }

  Future<void> _markDone(String subject, String status) async {
    final today = RoutineAssistant.dayOf(DateTime.now());
    final b = StringBuffer();
    final actions = <Map<String, dynamic>>[];

    // অ্যাপের আজকের রুটিন
    final tasks = await RoutineAssistant.loadDay(today);
    final t = RoutineIntentParser.findTasks(tasks, subject).where((x) => !(x.isCompleted || x.status == 'completed')).firstOrNull;
    if (t != null && status == StudyLogParser.statusDone) {
      await RoutineAssistant.complete(today, t);
      b.write(trx('✅ **${_name(t)}** done in today\'s routine (+10 XP).', '✅ আজকের রুটিনে **${_name(t)}** শেষ দাগালাম (+১০ XP)।'));
      actions.add(_act(trx('↩ Undo in app', '↩ অ্যাপে আগের মতো'), 'undo', _taskData(today, t)));
    }

    // শিট — শুধু শিট যোগ করা থাকলে আর শিট-মোড "পুরো" হলে; না হলে শিটের কথা বলিই না
    final useSheets = await StudyLogService.sheetsActive() && await StudyLogService.sheetMode() == 'full';
    List<SheetRowMatch> found = [];
    if (useSheets) {
      try {
        found = await SheetRoutineBridge.findRows(today, subject: subject);
      } on SheetsEditException catch (err) {
        if (err.kind != SheetsEditError.notConnected) rethrow;
        b.write(trx('\n\n🔗 Connect Google to update your sheet too.', '\n\n🔗 শিটেও লিখতে Google সংযোগ করুন।'));
        actions.add(_act(trx('🔗 Connect Google', '🔗 Google সংযোগ'), 'sheets_connect'));
      }
    }
    if (found.length == 1) {
      try {
        final r = await SheetRoutineBridge.applyToRow(found.first, status: status);
        if (b.isNotEmpty) b.write('\n');
        b.write(_editLine(r));
        actions.add(_act(trx('↩ Undo in sheet', '↩ শিটে আগের মতো'), 'sheet_undo_edit', {'edit': r.toJson()}));
      } on NeedStatusColumn catch (n) {
        if (b.isNotEmpty) _botSay(b.toString(), actions: actions);
        _askAddStatusColumn(n.match, status, 0, DateTime.now());
        return;
      }
    } else if (found.length > 1) {
      if (b.isNotEmpty) _botSay(b.toString(), actions: actions);
      _askWhichRow(found, status, 0, DateTime.now());
      return;
    } else if (b.isEmpty) {
      b.write(useSheets
          ? trx('🔍 I couldn\'t find "$subject" in today\'s routine or in your sheets.', '🔍 আজকের রুটিনে বা শিটে "$subject" পাইনি।')
          : trx('🔍 I couldn\'t find an unfinished "$subject" in today\'s routine.', '🔍 আজকের রুটিনে শেষ-না-হওয়া "$subject" পাইনি।'));
    }
    _botSay(b.toString(), actions: actions);
  }

  Future<void> _chooseLogSheet() async {
    final sheets = await StudyLogService.linkedSheets();
    final cur = await StudyLogService.logSheetUrl();
    final curName = cur.isEmpty
        ? trx('not chosen', 'বাছা হয়নি')
        : cur == StudyLogService.none
            ? trx('app only', 'শুধু অ্যাপে')
            : (await StudyLogService.sheetNameFor(cur) ?? cur);
    if (sheets.isEmpty) {
      _botSay(trx('📂 Add a Google Sheet in **My Study Sheets** first.', '📂 আগে **My Study Sheets**-এ একটা Google Sheet যোগ করুন।'),
          actions: [_act('📂 My Study Sheets', 'open_sheets')]);
      return;
    }
    _botSay(
      trx('📊 Log sheet now: **$curName**. Where should new logs go?', '📊 এখন লগ যাচ্ছে: **$curName**। নতুন লগ কোথায় রাখব?'),
      actions: [
        for (final s in sheets.take(4)) _act('📄 ${s.name}', 'log_set_sheet', {'url': s.url}),
        _act(trx('Only in the app', 'শুধু অ্যাপে রাখো'), 'log_sheet_none'),
      ],
    );
  }

  Future<void> _todayLog() async {
    final today = RoutineAssistant.dayOf(DateTime.now());
    final logs = await StudyLogService.logsOn(today);
    final per = <String, int>{};
    final total = await StudyHabitsService.studyMinutesOn(today, perSubject: per);
    final goal = await StudyHabitsService.getDailyGoal();
    final b = StringBuffer(trx('📊 **Today**: ${_mins(total)}', '📊 **আজ পড়েছেন**: ${_mins(total)}'));
    if (goal > 0) b.write(trx(' of ${_mins(goal)}', ' / লক্ষ্য ${_mins(goal)}'));
    if (per.isNotEmpty) {
      final top = per.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      b.write('\n');
      for (final e in top.take(6)) {
        b.write('\n• ${e.key}: ${_mins(e.value)}');
      }
    }
    if (logs.isNotEmpty) {
      b.write(trx('\n\n📝 Logs written in chat:', '\n\n📝 বটে লেখা লগ:'));
      for (final l in logs.take(8)) {
        final s = DateTime.fromMillisecondsSinceEpoch(l['start'] as int);
        final topic = (l['topic'] as String? ?? '').isEmpty ? '' : ' · ${l['topic']}';
        b.write('\n• ${_clock(s)} — ${l['subject']}$topic, ${_mins((l['minutes'] as num).toInt())} (${l['status']})');
      }
    } else {
      b.write(trx('\n\n📝 Tip: type _"studied English 2 hours - done"_ to log.', '\n\n📝 লগ রাখতে লিখুন: _"২ ঘণ্টা ইংরেজি পড়লাম - শেষ"_'));
    }
    _botSay(b.toString());
  }

  // ---------------- বাটন ----------------
  Future<void> _runStudyLogAction(String type, Map<String, dynamic> data) async {
    StudyLogEntry? entry() => data['entry'] == null ? null : StudyLogEntry.fromJson(Map<String, dynamic>.from(data['entry'] as Map));
    switch (type) {
      case 'log_undo':
        final e = entry()!;
        try {
          if (data['edit'] != null) await SheetRoutineBridge.revert(Map<String, dynamic>.from(data['edit'] as Map));
        } catch (err) {
          debugPrint('Sheet edit revert failed: $err');
        }
        await StudyLogService.undo(
          day: DateTime.fromMillisecondsSinceEpoch(data['day'] as int),
          taskId: data['taskId'] as String,
          before: data['before'] == null ? null : RoutineAssistant.taskFromJson(Map<String, dynamic>.from(data['before'] as Map)),
          logDocId: data['logDocId'] as String?,
          sheetRow: data['sheetRow'] == null ? null : SheetRowRef.fromJson(Map<String, dynamic>.from(data['sheetRow'] as Map)),
          entry: e,
        );
        _botSay(trx('↩ Log removed (app${data['sheetRow'] != null || data['edit'] != null ? ' and sheet' : ''}).',
            '↩ লগ বাতিল করলাম (অ্যাপ${data['sheetRow'] != null || data['edit'] != null ? ' ও শিট' : ''} থেকে)।'));
      case 'log_set_sheet':
        final url = data['url'] as String;
        await StudyLogService.setLogSheetUrl(url);
        final name = await StudyLogService.sheetNameFor(url) ?? '';
        final e = entry();
        if (e == null) {
          _botSay(trx('👍 New logs will go to **$name** → "${StudyLogService.tabTitle}".', '👍 এখন থেকে লগ যাবে **$name** → "${StudyLogService.tabTitle}" পাতায়।'));
          return;
        }
        await _writeLaterToSheet(e, name);
      case 'log_sheet_none':
        await StudyLogService.setLogSheetUrl(StudyLogService.none);
        _botSay(trx('👍 Logs will stay in the app. Say "change log sheet" anytime.', '👍 লগ শুধু অ্যাপে থাকবে। পরে বদলাতে লিখুন "লগ শিট বদলাও"।'));
      case 'sheets_connect':
        final ok = await SheetsEditService.connect();
        if (!ok) {
          _botSay(trx('Not connected.', 'সংযোগ হয়নি।'));
          return;
        }
        final e = entry();
        if (e == null) {
          _botSay(trx('🔗 Connected ✓ Send your message again.', '🔗 সংযোগ হয়েছে ✓ মেসেজটা আবার পাঠান।'));
          return;
        }
        await _writeLaterToSheet(e, await StudyLogService.sheetNameFor(await StudyLogService.logSheetUrl()) ?? '');
      case 'log_retry_sheet':
        await _writeLaterToSheet(entry()!, await StudyLogService.sheetNameFor(await StudyLogService.logSheetUrl()) ?? '');
      case 'sheet_pick_row':
      case 'sheet_add_status_col':
        final m = SheetRowMatch.fromJson(Map<String, dynamic>.from(data['match'] as Map));
        final when = DateTime.fromMillisecondsSinceEpoch(data['when'] as int);
        try {
          final r = await SheetRoutineBridge.applyToRow(m,
              status: data['status'] as String,
              minutes: (data['minutes'] as int?) ?? 0,
              when: when,
              allowAddColumn: type == 'sheet_add_status_col');
          _botSay(_editLine(r), actions: [_act(trx('↩ Undo', '↩ আগের মতো'), 'sheet_undo_edit', {'edit': r.toJson()})]);
        } on NeedStatusColumn catch (n) {
          _askAddStatusColumn(n.match, data['status'] as String, (data['minutes'] as int?) ?? 0, when);
        }
      case 'noop':
        _botSay(trx('👍 Okay, I left the sheet as it is.', '👍 ঠিক আছে, শিট যেমন ছিল তেমনই থাকল।'));
      case 'sheet_undo_edit':
        await SheetRoutineBridge.revert(Map<String, dynamic>.from(data['edit'] as Map));
        _botSay(trx('↩ Restored the sheet as it was.', '↩ শিটে আগের লেখা ফেরত দিলাম।'));
      case 'open_sheet':
        final url = data['url'] as String;
        if (!mounted) return;
        Navigator.push(context, MaterialPageRoute(builder: (_) => SheetViewerScreen(url: url, title: StudyLogService.tabTitle)));
      case 'open_sheets':
        if (!mounted) return;
        Navigator.push(context, MaterialPageRoute(builder: (_) => const MultiSheetManagerScreen()));
      default:
        await _runAppControlAction(type, data);
    }
  }

  /// সংযোগ/শিট বাছাইয়ের পরে আগের লগটা শিটে লেখা (+ রুটিন/সিলেবাস সারি)
  Future<void> _writeLaterToSheet(StudyLogEntry e, String name) async {
    final (w, row) = await StudyLogService.writeToSheet(e);
    if (w != SheetWrite.written || row == null) {
      await _askAboutSheet(w, e);
      return;
    }
    final b = StringBuffer(trx('📊 Written to **$name** → "${StudyLogService.tabTitle}", row ${row.row}.',
        '📊 শিট **$name** → "${StudyLogService.tabTitle}" পাতার ${_d('${row.row}')} নম্বর সারিতে লিখলাম।'));
    try {
      final found = await SheetRoutineBridge.findRows(RoutineAssistant.dayOf(e.start), subject: e.subject, topic: e.topic);
      if (found.length == 1) {
        final r = await SheetRoutineBridge.applyToRow(found.first, status: e.status, minutes: e.minutes, when: e.end);
        b.write('\n${_editLine(r)}');
      } else if (found.length > 1) {
        _botSay(b.toString(), actions: [_act(trx('📄 Open sheet', '📄 শিট দেখুন'), 'open_sheet', {'url': row.url})]);
        _askWhichRow(found, e.status, e.minutes, e.end);
        return;
      }
    } on NeedStatusColumn catch (n) {
      _botSay(b.toString(), actions: [_act(trx('📄 Open sheet', '📄 শিট দেখুন'), 'open_sheet', {'url': row.url})]);
      _askAddStatusColumn(n.match, e.status, e.minutes, e.end);
      return;
    } catch (err) {
      debugPrint('Sheet row update skipped: $err');
    }
    _botSay(b.toString(), actions: [_act(trx('📄 Open sheet', '📄 শিট দেখুন'), 'open_sheet', {'url': row.url})]);
  }
}
