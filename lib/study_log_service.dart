import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'daily_routine.dart';
import 'google_sheet_routine_service.dart';
import 'multi_sheet_manager_screen.dart' show SheetFolder, SheetFolderStorage;
import 'routine_assistant.dart';
import 'routine_intent.dart';
import 'sheet_viewer_screen.dart' show sheetIdFromUrl, gidFromUrl;
import 'sheets_edit_service.dart';
import 'study_habits_service.dart';
import 'study_log.dart';

/// শিটে লেখা কোথায় হলো (Undo করতে লাগে)
class SheetRowRef {
  final String url;
  final String title;
  final String gid;
  final int row;
  const SheetRowRef(this.url, this.title, this.gid, this.row);

  Map<String, dynamic> toJson() => {'url': url, 'title': title, 'gid': gid, 'row': row};
  factory SheetRowRef.fromJson(Map<String, dynamic> j) =>
      SheetRowRef(j['url'] as String, j['title'] as String, j['gid'] as String, (j['row'] as num).toInt());
}

/// শিটে লেখার ফল
enum SheetWrite { written, noSheetChosen, sheetOff, notConnected, noPermission, failed }

class StudyLogSaveResult {
  final Task task;
  final Task? before; // আগে থেকে থাকা টাস্ক (Undo-তে ফেরত)
  final bool completedExisting;
  final String? logDocId;
  final SheetWrite sheet;
  final SheetRowRef? sheetRow;
  final String? sheetName;
  final int todayMinutes;
  final int goalMinutes;

  /// রুটিন/সিলেবাস শিটের সারিতে যা বদলানো হলো (একটাই মিললে)
  final SheetEditResult? sheetEdit;

  /// একাধিক টপিক মিললে কোনটা — বট জিজ্ঞেস করবে
  final List<SheetRowMatch> sheetChoices;

  /// মেলা সারির টেবিলে "অবস্থা" কলাম নেই — বট জিজ্ঞেস করবে যোগ করবে কি না
  final SheetRowMatch? needsStatusColumn;
  const StudyLogSaveResult({
    this.needsStatusColumn,
    this.sheetEdit,
    this.sheetChoices = const [],
    required this.task,
    required this.before,
    required this.completedExisting,
    required this.logDocId,
    required this.sheet,
    required this.sheetRow,
    required this.sheetName,
    required this.todayMinutes,
    required this.goalMinutes,
  });
}

/// বটের লেখা পড়ার লগ: অ্যাপের রুটিনে + Firestore-এ + Google Sheet-এর "পড়ার লগ" পাতায়।
class StudyLogService {
  static const _sheetKey = 'study_log_sheet_url'; // '' = এখনো বাছেনি, 'none' = শিটে নয়
  static const tabTitle = 'পড়ার লগ';
  static const header = ['তারিখ', 'লেখার সময়', 'শুরু', 'শেষ', 'বিষয়', 'টপিক', 'সময় (মিনিট)', 'অবস্থা', 'মন্তব্য'];
  static const none = 'none';

  /// বট শিট নিয়ে কতটুকু করবে: 'off' = কিছুই না, 'log' = শুধু "পড়ার লগ" পাতা, 'full' = লগ + রুটিন/সিলেবাস সারি
  static const _modeKey = 'bot_sheet_mode';
  static Future<String> sheetMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_modeKey) ?? 'full';
  }

  static Future<void> setSheetMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modeKey, mode);
  }

  /// শিট নিয়ে বট আদৌ কথা বলবে কি না (শিট যোগ আছে আর মোড বন্ধ না)
  static Future<bool> sheetsActive() async => (await sheetMode()) != 'off' && (await linkedSheets()).isNotEmpty;

  static Future<String> logSheetUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_sheetKey) ?? '';
  }

  static Future<void> setLogSheetUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sheetKey, url);
  }

  static Future<List<SheetFolder>> linkedSheets() async =>
      (await SheetFolderStorage.loadAll()).where((f) => f.url.trim().isNotEmpty && sheetIdFromUrl(f.url) != null).toList();

  static Future<String?> sheetNameFor(String url) async {
    for (final f in await SheetFolderStorage.loadAll()) {
      if (f.url.trim() == url.trim()) return f.name;
    }
    return null;
  }

  static List<String> rowFor(StudyLogEntry e, DateTime written) {
    String t(DateTime d) => DateFormat('h:mm a').format(d);
    return [
      DateFormat('dd/MM/yyyy').format(e.start),
      DateFormat('dd/MM/yyyy h:mm a').format(written),
      t(e.start),
      t(e.end),
      e.subject,
      e.topic,
      '${e.minutes}',
      e.status,
      e.raw,
    ];
  }

  /// সব জায়গায় লেখে। অ্যাপের অংশ ভুল হলে exception; শিটের ভুল ফলাফলে জানায়।
  static Future<StudyLogSaveResult> save(StudyLogEntry e) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Not logged in');
    final day = RoutineAssistant.dayOf(e.start);

    // ১) অ্যাপের রুটিন
    final (task, before, completedExisting) = await RoutineAssistant.logStudy(day, e);

    // ২) Firestore-এ লগ
    String? docId;
    try {
      final ref = await FirebaseFirestore.instance.collection('users').doc(user.uid).collection('study_log').add({
        'date': RoutineAssistant.dayId(day),
        'createdAt': FieldValue.serverTimestamp(),
        ...e.toJson(),
        'taskId': task.id,
      });
      docId = ref.id;
    } catch (err) {
      debugPrint('study_log write failed: $err');
    }

    // ৩) Google Sheet — শুধু শিট যোগ করা থাকলে আর শিট-মোড বন্ধ না থাকলে (না হলে চুপচাপ শুধু অ্যাপে)
    final mode = await sheetMode();
    final hasSheets = (await linkedSheets()).isNotEmpty;
    final useSheets = hasSheets && mode != 'off';
    final (sheet, row) = useSheets ? await writeToSheet(e) : (SheetWrite.sheetOff, null);
    if (row != null && docId != null) {
      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .collection('study_log')
            .doc(docId)
            .update({'sheet': row.toJson()});
      } catch (_) {}
    }

    // ৪) রুটিন/সিলেবাস শিটে ওই বিষয়ের সারি থাকলে সেখানেও লেখা
    SheetEditResult? edit;
    var choices = <SheetRowMatch>[];
    SheetRowMatch? needsColumn;
    if (useSheets && mode == 'full' && sheet != SheetWrite.notConnected) {
      try {
        final found = await SheetRoutineBridge.findRows(day, subject: e.subject, topic: e.topic);
        if (found.length == 1) {
          edit = await SheetRoutineBridge.applyToRow(found.first, status: e.status, minutes: e.minutes, when: e.end);
        } else if (found.length > 1) {
          choices = found;
        }
      } on NeedStatusColumn catch (n) {
        needsColumn = n.match;
      } catch (err) {
        debugPrint('Sheet row update skipped: $err');
      }
    }

    final today = await StudyHabitsService.studyMinutesOn(DateTime.now());
    final goal = await StudyHabitsService.getDailyGoal();
    try {
      await StudyHabitsService.maybeAwardGoalXp(today);
    } catch (_) {}

    return StudyLogSaveResult(
      needsStatusColumn: needsColumn,
      sheetEdit: edit,
      sheetChoices: choices,
      task: task,
      before: before,
      completedExisting: completedExisting,
      logDocId: docId,
      sheet: sheet,
      sheetRow: row,
      sheetName: row == null ? null : await sheetNameFor(row.url),
      todayMinutes: today,
      goalMinutes: goal,
    );
  }

  /// শুধু শিটে লেখা (পরে আবার চেষ্টা করতেও এটা)
  static Future<(SheetWrite, SheetRowRef?)> writeToSheet(StudyLogEntry e, {String? url}) async {
    final target = url ?? await logSheetUrl();
    if (target == none) return (SheetWrite.sheetOff, null);
    if (target.isEmpty) return (SheetWrite.noSheetChosen, null);
    final id = sheetIdFromUrl(target);
    if (id == null) return (SheetWrite.noSheetChosen, null);
    if (!await SheetsEditService.connectSilently()) return (SheetWrite.notConnected, null);
    try {
      final gid = await SheetsEditService.ensureTab(id, tabTitle, header);
      final row = await SheetsEditService.appendRow(id, tabTitle, rowFor(e, DateTime.now()));
      return (SheetWrite.written, SheetRowRef(target, tabTitle, gid, row ?? 0));
    } on SheetsEditException catch (err) {
      debugPrint('Log sheet write failed: $err');
      if (err.kind == SheetsEditError.noPermission) return (SheetWrite.noPermission, null);
      if (err.kind == SheetsEditError.notConnected) return (SheetWrite.notConnected, null);
      return (SheetWrite.failed, null);
    } catch (err) {
      debugPrint('Log sheet write failed: $err');
      return (SheetWrite.failed, null);
    }
  }

  /// লগ বাতিল: রুটিন আগের মতো, Firestore থেকে মোছা, শিটের সারি মোছা
  static Future<void> undo({
    required DateTime day,
    required String taskId,
    Task? before,
    String? logDocId,
    SheetRowRef? sheetRow,
    required StudyLogEntry entry,
  }) async {
    if (before != null) {
      await RoutineAssistant.restore(day, before);
    } else {
      await RoutineAssistant.removeTask(day, taskId);
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && logDocId != null) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).collection('study_log').doc(logDocId).delete();
      } catch (_) {}
    }
    if (sheetRow != null && sheetRow.row > 0) {
      final id = sheetIdFromUrl(sheetRow.url)!;
      // সারিটা এখনো আমাদের লেখাই কি না দেখে মুছি (এর মধ্যে কেউ বদলালে ভুল সারি মুছবে না)
      final rows = await SheetsEditService.values(id, sheetRow.title);
      final i = sheetRow.row - 1;
      final mine = i >= 0 &&
          i < rows.length &&
          rows[i].length > 4 &&
          rows[i][4] == entry.subject &&
          (rows[i].length <= 8 || rows[i][8] == entry.raw);
      if (mine) await SheetsEditService.deleteRow(id, sheetRow.gid, sheetRow.row);
    }
  }

  /// আজকের লগগুলো (বটে "আজ কত পড়লাম")
  static Future<List<Map<String, dynamic>>> logsOn(DateTime day) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('study_log')
        .where('date', isEqualTo: RoutineAssistant.dayId(day))
        .get();
    final list = snap.docs.map((d) => d.data()).toList()
      ..sort((a, b) => ((a['start'] as int?) ?? 0).compareTo((b['start'] as int?) ?? 0));
    return list;
  }
}


/// শিটের একটা সারি যেখানে বট লিখতে পারে
class SheetRowMatch {
  final String url;
  final String sheetName;
  final String tab;
  final int row; // শিটের আসল সারি নম্বর (1 থেকে)
  final String label; // মানুষকে দেখানোর জন্য (টপিকের নাম)
  final bool routine; // true = তারিখওয়ালা রুটিন, false = সিলেবাস ট্র্যাকার
  const SheetRowMatch(this.url, this.sheetName, this.tab, this.row, this.label, this.routine);

  Map<String, dynamic> toJson() => {'url': url, 'name': sheetName, 'tab': tab, 'row': row, 'label': label, 'routine': routine};
  factory SheetRowMatch.fromJson(Map<String, dynamic> j) => SheetRowMatch(j['url'] as String, j['name'] as String? ?? '',
      j['tab'] as String, (j['row'] as num).toInt(), j['label'] as String? ?? '', j['routine'] == true);
}

/// শিটে কী বদলানো হলো (Undo-তে আগের লেখা ফেরত)
class SheetEditResult {
  final SheetRowMatch match;
  final Map<int, String> oldValues;
  final Map<int, String> newValues;
  final Map<int, String> headers; // কলাম → হেডারের লেখা (বার্তায় দেখাতে)
  const SheetEditResult(this.match, this.oldValues, this.newValues, this.headers);

  Map<String, dynamic> toJson() => {
        'match': match.toJson(),
        'old': {for (final e in oldValues.entries) '${e.key}': e.value},
      };
}

/// শিটের কলাম চেনা (রুটিন শিট আর সিলেবাস ট্র্যাকার দুটোই)
class _Cols {
  int date = -1, status = -1, time = -1, doneDate = -1, percent = -1;
  bool timeInHours = true;
  List<int> topic = [];

  static final _dateH = RegExp(r'(তারিখ|date)', caseSensitive: false);
  static final _doneDateH = RegExp(r'(সম্পন্ন করার|শেষের তারিখ|complet|finish)', caseSensitive: false);
  static final _topicH = RegExp(
      r'(টপিক|বিষয়বস্তু|বিষয়বস্তু|অধ্যায়|অধ্যায়|chapter|topic|বিষয়|বিষয়|subject|মডিউল|সেশন|অংশ|শাখা|টাস্ক|task|সিলেবাস|title|course)',
      caseSensitive: false);
  static final _statusH = RegExp(r'(স্ট্যাটাস|status|অবস্থা)', caseSensitive: false);
  static final _timeH = RegExp(r'(পড়ার সময়|পড়ার সময়|সময় \(ঘণ্টা\)|ঘণ্টা|ঘন্টা|hours?|study time|time spent|মিনিট|minutes)', caseSensitive: false);
  static final _startEndH = RegExp(r'(শুরু|শেষ\b|start|end|মোট পড়ার)', caseSensitive: false);
  static final _percentH = RegExp(r'(প্রস্তুতি\s*%|progress|অগ্রগতি)', caseSensitive: false);

  /// এই সারিটা হেডার হলে কলামগুলো, না হলে null
  static _Cols? read(List<String> row) {
    final c = _Cols();
    for (var i = 0; i < row.length; i++) {
      final h = row[i].trim();
      if (h.isEmpty || h.length > 45) continue;
      if (_doneDateH.hasMatch(h) && _dateH.hasMatch(h)) {
        c.doneDate = c.doneDate < 0 ? i : c.doneDate;
      } else if (_dateH.hasMatch(h)) {
        c.date = c.date < 0 ? i : c.date;
      } else if (_statusH.hasMatch(h)) {
        c.status = c.status < 0 ? i : c.status;
      } else if (_percentH.hasMatch(h)) {
        c.percent = c.percent < 0 ? i : c.percent;
      } else if (_timeH.hasMatch(h) && !_startEndH.hasMatch(h)) {
        if (c.time < 0) {
          c.time = i;
          c.timeInHours = !RegExp(r'(মিনিট|minute)', caseSensitive: false).hasMatch(h);
        }
      } else if (_topicH.hasMatch(h)) {
        c.topic.add(i);
      }
    }
    if (c.topic.isEmpty) return null;
    if (c.status < 0 && c.date < 0) return null;
    return c;
  }
}

/// শিটের রুটিন ↔ অ্যাপ: বটের কথায় শিট থেকে রুটিন বসানো, শিটে পড়া/অবস্থা লেখা।
class SheetRoutineBridge {
  static const _bnDigits = '০১২৩৪৫৬৭৮৯';
  static String _digits(String s) {
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = _bnDigits.indexOf(ch);
      b.write(i >= 0 ? '$i' : ch);
    }
    return b.toString();
  }

  /// শিটের তারিখ পড়া (বাংলা অঙ্কও); না বুঝলে null
  static DateTime? parseDate(String? raw) {
    if (raw == null) return null;
    final s = _digits(raw.trim());
    if (s.isEmpty) return null;
    const formats = ['yyyy-MM-dd', 'dd/MM/yyyy', 'd/M/yyyy', 'dd-MM-yyyy', 'd-M-yyyy', 'dd.MM.yyyy', 'd MMM yyyy', 'd MMMM yyyy', 'MMM d, yyyy', 'MM/dd/yyyy'];
    for (final f in formats) {
      try {
        return DateFormat(f, 'en').parseStrict(s);
      } catch (_) {}
    }
    final lower = s.toLowerCase();
    const words = ['today', 'আজ', 'tomorrow', 'আগামীকাল', 'saturday', 'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday',
      'শনিবার', 'রবিবার', 'সোমবার', 'মঙ্গলবার', 'বুধবার', 'বৃহস্পতিবার', 'শুক্রবার', 'শনি', 'রবি', 'সোম', 'মঙ্গল', 'বুধ', 'বৃহস্পতি', 'শুক্র'];
    if (words.contains(lower)) return GoogleSheetRoutineService.parseTargetDate(lower, DateTime.now());
    return null;
  }

  /// শিট(গুলো) থেকে [from] দিন থেকে [days] দিনের রুটিন অ্যাপে বসায়। (দিন → কয়টা) ফেরত দেয়।
  static Future<Map<DateTime, int>> importDays(DateTime from, int days) async {
    final sheets = await StudyLogService.linkedSheets();
    if (sheets.isEmpty) throw const NoSheetLinked();
    final wanted = {for (var i = 0; i < days; i++) RoutineAssistant.dayId(from.add(Duration(days: i)))};
    final rows = <Map<String, String>>[];
    final out = <DateTime, int>{};
    for (final f in sheets) {
      for (final r in await _rowsOf(f.url)) {
        final d = parseDate(r['date']);
        if (d == null || !wanted.contains(RoutineAssistant.dayId(d))) continue;
        // শিটের লেখা যেমনই হোক, ঠিক দিনটা পাকা করে দিই
        rows.add({...r, 'date': DateFormat('yyyy-MM-dd').format(d)});
        final day = RoutineAssistant.dayOf(d);
        out[day] = (out[day] ?? 0) + 1;
      }
    }
    if (rows.isEmpty) return {};
    await GoogleSheetRoutineService.syncRowsToFirestore(rows: rows);
    return out;
  }

  /// একটা শিটের রুটিন সারি: লিংক থেকে (CSV), না হলে Google অ্যাকাউন্টে (private শিট)
  static Future<List<Map<String, String>>> _rowsOf(String url) async {
    try {
      return GoogleSheetRoutineService.parseCsvToRows(await GoogleSheetRoutineService.fetchCsvContent(url));
    } catch (e) {
      debugPrint('Sheet CSV failed, trying API: $e');
    }
    final id = sheetIdFromUrl(url);
    if (id == null || !await SheetsEditService.connectSilently()) return [];
    final out = <Map<String, String>>[];
    for (final tab in await _tabsFor(url)) {
      final raw = await SheetsEditService.values(id, tab.title);
      out.addAll(GoogleSheetRoutineService.parseCsvToRows(_toCsv(raw)));
    }
    return out;
  }

  static String _toCsv(List<List<String>> rows) => rows
      .map((r) => r.map((c) => (c.contains(',') || c.contains('"') || c.contains('\n')) ? '"${c.replaceAll('"', '""')}"' : c).join(','))
      .join('\n');

  static Future<List<({String title, String gid})>> _tabsFor(String url) async {
    final id = sheetIdFromUrl(url)!;
    final all = await SheetsEditService.tabs(id);
    final gid = gidFromUrl(url);
    // লিংকে নির্দিষ্ট পাতা থাকলেও সিলেবাস ট্র্যাকারের অন্য পাতাগুলোতে খুঁজতে হয়, তাই সেটা আগে রাখি
    final list = all.where((t) => t.title != StudyLogService.tabTitle).toList();
    if (gid != null) list.sort((a, b) => (a.gid == gid ? 0 : 1).compareTo(b.gid == gid ? 0 : 1));
    return list.take(15).toList();
  }

  /// একটা পাতার সারিগুলোর মধ্যে খোঁজা (ইন্টারনেট লাগে না, টেস্ট করা যায়)।
  /// [dayId] = yyyy-MM-dd। row = শিটের আসল সারি নম্বর।
  static List<({int row, String label, bool routine, int score})> locate(List<List<String>> rows, String dayId,
      {required String subject, String topic = '', String tabTitle = ''}) {
    final out = <({int row, String label, bool routine, int score})>[];
    final tabMentionsSubject = RoutineIntentParser.mentions(tabTitle.replaceAll('_', ' '), subject);
    _Cols? cols;
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final h = _Cols.read(row);
      if (h != null) {
        cols = h;
        continue;
      }
      if (cols == null) continue;
      final hay = [for (final c in cols.topic) if (c < row.length) row[c]].join(' ');
      if (hay.trim().isEmpty) continue;
      final label = [for (final c in cols.topic) if (c < row.length && row[c].trim().isNotEmpty) row[c].trim()].join(' · ');

      // ১) রুটিন: তারিখ মেলে + বিষয়
      if (cols.date >= 0 && cols.date < row.length) {
        final d = parseDate(row[cols.date]);
        if (d != null && RoutineAssistant.dayId(d) == dayId && RoutineIntentParser.mentions(hay, subject)) {
          out.add((row: r + 1, label: label, routine: true, score: 10));
          continue;
        }
        if (d != null) continue; // অন্য দিনের রুটিন সারি — সিলেবাস হিসেবে ধরব না
      }
      // ২) সিলেবাস: টপিক (না দিলে বিষয়) মেলে
      if (cols.status < 0) continue;
      final q = topic.trim().isNotEmpty ? topic : subject;
      if (!RoutineIntentParser.mentions(hay, q)) continue;
      var score = 1;
      if (tabMentionsSubject) score += 2;
      if (topic.trim().isNotEmpty && RoutineIntentParser.mentions(hay, subject)) score += 1;
      out.add((row: r + 1, label: label, routine: false, score: score));
    }
    return out;
  }

  /// [day]-এর [subject]/[topic] কোন সারিতে আছে। রুটিন সারি (তারিখ মেলে) আগে; না হলে সিলেবাসের টপিক।
  static Future<List<SheetRowMatch>> findRows(DateTime day, {required String subject, String topic = ''}) async {
    final sheets = await StudyLogService.linkedSheets();
    if (sheets.isEmpty) throw const NoSheetLinked();
    if (!await SheetsEditService.connectSilently()) throw const SheetsEditException(SheetsEditError.notConnected);
    final target = RoutineAssistant.dayId(day);
    final routine = <SheetRowMatch>[];
    final syllabus = <(SheetRowMatch, int)>[];

    for (final f in sheets) {
      final id = sheetIdFromUrl(f.url)!;
      for (final tab in await _tabsFor(f.url)) {
        final rows = await SheetsEditService.values(id, tab.title);
        for (final m in locate(rows, target, subject: subject, topic: topic, tabTitle: tab.title)) {
          final match = SheetRowMatch(f.url, f.name, tab.title, m.row, m.label, m.routine);
          if (m.routine) {
            routine.add(match);
          } else {
            syllabus.add((match, m.score));
          }
        }
      }
    }
    if (routine.isNotEmpty) return routine;
    if (syllabus.isEmpty) return [];
    final best = syllabus.map((e) => e.$2).reduce((a, b) => a > b ? a : b);
    return syllabus.where((e) => e.$2 == best).map((e) => e.$1).take(6).toList();
  }

  /// [m] সারিতে অবস্থা লেখে; [minutes] > 0 হলে "পড়ার সময়" কলামে যোগ করে,
  /// শেষ হলে "সম্পন্ন করার তারিখ" আর "প্রস্তুতি %" = 100%। আগের লেখা ফেরত দেয় (Undo)।
  static Future<SheetEditResult> applyToRow(SheetRowMatch m,
      {required String status, int minutes = 0, DateTime? when, bool allowAddColumn = false}) async {
    final id = sheetIdFromUrl(m.url)!;
    final rows = await SheetsEditService.values(id, m.tab);
    _Cols? cols;
    var headerRow = -1;
    for (var r = 0; r < m.row - 1 && r < rows.length; r++) {
      final h = _Cols.read(rows[r]);
      if (h != null) {
        cols = h;
        headerRow = r;
      }
    }
    if (cols == null) throw const SheetsEditException(SheetsEditError.other, 'header not found');
    final row = m.row - 1 < rows.length ? rows[m.row - 1] : <String>[];
    String cell(int c) => c >= 0 && c < row.length ? row[c] : '';
    final header = rows[headerRow];
    final changes = <int, String>{};
    final headers = <int, String>{};

    // অবস্থা কলাম না থাকলে হেডারে যোগ
    var statusCol = cols.status;
    if (statusCol < 0) {
      // আন্দাজে শিটের গঠন বদলাব না: আগে জিজ্ঞেস
      if (!allowAddColumn) throw NeedStatusColumn(m);
      statusCol = header.length;
      await SheetsEditService.updateCells(id, m.tab, headerRow + 1, {statusCol: 'অবস্থা'});
    }
    changes[statusCol] = m.routine ? sheetStatus(status) : syllabusStatus(status);
    headers[statusCol] = statusCol < header.length ? header[statusCol] : 'অবস্থা';

    if (minutes > 0 && cols.time >= 0) {
      final old = double.tryParse(_digits(cell(cols.time)).replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
      final add = cols.timeInHours ? minutes / 60 : minutes.toDouble();
      final total = old + add;
      changes[cols.time] = cols.timeInHours ? (total == total.roundToDouble() ? total.toStringAsFixed(0) : total.toStringAsFixed(1)) : '${total.round()}';
      headers[cols.time] = header[cols.time];
    }
    if (status == StudyLogParser.statusDone) {
      if (cols.doneDate >= 0) {
        changes[cols.doneDate] = DateFormat('yyyy-MM-dd').format(when ?? DateTime.now());
        headers[cols.doneDate] = header[cols.doneDate];
      }
      if (cols.percent >= 0 && !m.routine) {
        changes[cols.percent] = '100%';
        headers[cols.percent] = header[cols.percent];
      }
    }
    final oldValues = {for (final c in changes.keys) c: cell(c)};
    await SheetsEditService.updateCells(id, m.tab, m.row, changes);
    return SheetEditResult(m, oldValues, changes, headers);
  }

  /// Undo: আগের লেখা ফেরত
  static Future<void> revert(Map<String, dynamic> json) async {
    final m = SheetRowMatch.fromJson(Map<String, dynamic>.from(json['match'] as Map));
    final old = {for (final e in (json['old'] as Map).entries) int.parse(e.key as String): e.value as String};
    await SheetsEditService.updateCells(sheetIdFromUrl(m.url)!, m.tab, m.row, old);
  }

  /// রুটিন শিটের অবস্থা (শিট ইমপোর্ট "সম্পন্ন" দেখে শেষ ধরে)
  static String sheetStatus(String logStatus) {
    if (logStatus == StudyLogParser.statusDone) return 'সম্পন্ন';
    if (logStatus == StudyLogParser.statusPartial) return 'আংশিক';
    return 'বাকি';
  }

  /// সিলেবাস ট্র্যাকারের অবস্থা: সম্পন্ন / চলমান
  static String syllabusStatus(String logStatus) => logStatus == StudyLogParser.statusDone ? 'সম্পন্ন' : 'চলমান';
}

class NoSheetLinked implements Exception {
  const NoSheetLinked();
}

/// মেলা সারির টেবিলে "অবস্থা" কলাম নেই
class NeedStatusColumn implements Exception {
  final SheetRowMatch match;
  const NeedStatusColumn(this.match);
}
