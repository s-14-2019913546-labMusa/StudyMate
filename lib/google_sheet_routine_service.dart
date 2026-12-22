import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'daily_routine.dart';

class GoogleSheetRoutineService {
  static const String _prefKeySheetUrl = 'saved_google_sheet_routine_url';

  /// Save the sheet URL for quick 1-tap re-sync
  static Future<void> saveSheetUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKeySheetUrl, url.trim());
  }

  /// Get the saved sheet URL
  static Future<String?> getSavedSheetUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefKeySheetUrl);
  }

  /// Convert a normal Google Sheet link to a direct CSV export link
  static String? convertToCsvUrl(String inputUrl) {
    final trimmed = inputUrl.trim();
    if (trimmed.isEmpty) return null;

    // If it's already a direct CSV or gviz link
    if (trimmed.contains('format=csv') || trimmed.contains('tqx=out:csv')) {
      return trimmed;
    }

    // Extract Spreadsheet ID from standard Google Sheet URL
    // e.g. https://docs.google.com/spreadsheets/d/1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms/edit...
    final regex = RegExp(r'/spreadsheets/d/([a-zA-Z0-9-_]+)');
    final match = regex.firstMatch(trimmed);

    if (match != null && match.groupCount >= 1) {
      final sheetId = match.group(1);
      // Check for specific sheet gid (tab)
      final gidRegex = RegExp(r'[#&?]gid=([0-9]+)');
      final gidMatch = gidRegex.firstMatch(trimmed);
      final gidParam = (gidMatch != null && gidMatch.groupCount >= 1) 
          ? '&gid=${gidMatch.group(1)}' 
          : '';

      return 'https://docs.google.com/spreadsheets/d/$sheetId/export?format=csv$gidParam';
    }

    // If already a valid raw HTTP URL, return as-is
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }

    return null;
  }

  /// Fetch CSV from Google Sheets URL
  static Future<String> fetchCsvContent(String rawUrl) async {
    final csvUrl = convertToCsvUrl(rawUrl);
    if (csvUrl == null) {
      throw Exception('Invalid Google Sheets URL. Please check the link.');
    }

    final response = await http.get(Uri.parse(csvUrl)).timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw Exception('Connection timed out. Check your internet connection.'),
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Could not access Google Sheet (Status: ${response.statusCode}). '
        'Make sure Link Sharing is set to "Anyone with the link can view".',
      );
    }

    final content = utf8.decode(response.bodyBytes);
    if (content.contains('<!DOCTYPE html>') || content.contains('<html')) {
      throw Exception(
        'The Google Sheet is private. In Google Sheets, click "Share" and set '
        'Access to "Anyone with the link can view".',
      );
    }

    return content;
  }

  /// সিলেবাস ট্র্যাকারের "সম্পন্ন করার তারিখ" রুটিনের তারিখ নয়।
  static final _doneDateHeader = RegExp(
      r'(সম্পন্ন করার|শেষের তারিখ|আপডেট|complet|finish|updated?\b|last )',
      caseSensitive: false);
  static final _progressHeader =
      RegExp(r'(প্রস্তুতি\s*%|অগ্রগতি|progress)', caseSensitive: false);

  /// বাংলা "য়" এক অক্ষরে (U+09DF) বা দুই অক্ষরে (য + ়) লেখা যায়; দুটোকেই এক ধরা হয়।
  static String _header(String raw) =>
      raw.trim().toLowerCase().replaceAll('\u09DF', '\u09AF\u09BC');

  static bool _isRoutineDateHeader(String h) =>
      (h.contains('তারিখ') || h.contains('date')) && !_doneDateHeader.hasMatch(h);

  /// বিষয় বা টপিক কিছু একটা আছে — না থাকলে সেটা টাস্ক নয়।
  static bool hasTaskContent(Map<String, String> row) =>
      (row['subject'] ?? '').trim().isNotEmpty ||
      (row['topic'] ?? '').trim().isNotEmpty ||
      (row['title'] ?? '').trim().isNotEmpty;

  /// Parse CSV string into structured task rows with smart multi-table detection
  static List<Map<String, String>> parseCsvToRows(String csvContent) {
    final List<Map<String, String>> rows = [];
    final rawLines = const LineSplitter().convert(csvContent);
    if (rawLines.isEmpty) return rows;

    final parsedRows = rawLines.map((line) => _parseCsvLine(line)).toList();
    if (parsedRows.isEmpty) return rows;

    // 1. Scan for all table header rows across the entire sheet
    final List<int> headerIndices = [];
    for (int r = 0; r < parsedRows.length; r++) {
      final row = parsedRows[r];
      bool hasDateCol = false;
      bool hasSubOrTopicCol = false;

      for (final cell in row) {
        final lower = _header(cell);
        if (_isRoutineDateHeader(lower)) {
          hasDateCol = true;
        }
        if (lower.contains('বিষয়') ||
            lower.contains('মডিউল') ||
            lower.contains('সেশন') ||
            lower.contains('পরীক্ষা') ||
            lower.contains('রুটিন ধরন') ||
            lower.contains('subject') ||
            lower.contains('course') ||
            lower.contains('topic') ||
            lower.contains('অধ্যায়') ||
            lower.contains('টাস্ক') ||
            lower.contains('সিলেবাস')) {
          hasSubOrTopicCol = true;
        }
      }

      if (hasDateCol && hasSubOrTopicCol) {
        headerIndices.add(r);
      }
    }

    // Fallback: If no multi-table header detected, treat row 0 as header (single table)
    if (headerIndices.isEmpty) {
      return _parseSingleTable(parsedRows);
    }

    // 2. Process each detected table block
    for (final hIdx in headerIndices) {
      final headerRow = parsedRows[hIdx];
      int dateCol = -1;
      int subCol = -1;
      final List<int> topicCols = [];
      int durCol = -1;
      int startCol = -1;
      int endCol = -1;
      int statusCol = -1;
      int noteCol = -1;

      for (int c = 0; c < headerRow.length; c++) {
        final h = _header(headerRow[c]);
        if (h.isEmpty) continue;

        if (dateCol == -1 && _isRoutineDateHeader(h)) {
          dateCol = c;
        } else if (subCol == -1 &&
            (h.contains('বিষয়') ||
                h.contains('মডিউল') ||
                h.contains('সেশন') ||
                h.contains('রুটিন ধরন') ||
                h.contains('subject') ||
                h.contains('course'))) {
          subCol = c;
        } else if (h.contains('অধ্যায়') ||
            h.contains('topic') ||
            h.contains('chapter') ||
            h.contains('title') ||
            h.contains('টাস্ক') ||
            h.contains('সিলেবাস') ||
            h.contains('focus') ||
            h.contains('mcq') ||
            h.contains('written')) {
          topicCols.add(c);
        } else if (durCol == -1 &&
            (h.contains('ঘণ্টা') ||
                h.contains('duration') ||
                h.contains('সময়') ||
                h.contains('মিনিট') ||
                h.contains('min') ||
                h.contains('hour'))) {
          durCol = c;
        } else if (startCol == -1 && (h.contains('start') || h.contains('শুরু') || h.contains('from'))) {
          startCol = c;
        } else if (endCol == -1 && (h.contains('end') || h.contains('শেষ') || h.contains('to'))) {
          endCol = c;
        } else if (statusCol == -1 && (h.contains('status') || h.contains('স্ট্যাটাস') || h.contains('অবস্থা'))) {
          statusCol = c;
        } else if (noteCol == -1 &&
            (h.contains('নোট') ||
                h.contains('মন্তব্য') ||
                h.contains('রেফারেন্স') ||
                h.contains('লক্ষ্য') ||
                h.contains('note'))) {
          noteCol = c;
        }
      }

      if (dateCol == -1) continue;

      // Detect category from banner rows preceding this header
      String category = 'Study';
      for (int prev = (hIdx - 3 < 0 ? 0 : hIdx - 3); prev < hIdx; prev++) {
        final textPrev = parsedRows[prev].join(' ');
        if (textPrev.contains('বিসিএস') || textPrev.contains('BCS')) {
          category = 'BCS Study';
          break;
        } else if (textPrev.contains('ব্যাংক') || textPrev.contains('Bank')) {
          category = 'Bank Job';
          break;
        }
      }

      // Read rows below this table header
      for (int r = hIdx + 1; r < parsedRows.length; r++) {
        final dataRow = parsedRows[r];
        if (dataRow.every((cell) => cell.trim().isEmpty)) break; // empty row terminates this table block

        if (dateCol >= dataRow.length) break;
        final rawDate = dataRow[dateCol].trim();
        if (rawDate.isEmpty) break;

        // Check if rawDate is a date or day
        final isDateLike = RegExp(r'\d{4}-\d{2}-\d{2}').hasMatch(rawDate) ||
            RegExp(r'\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}').hasMatch(rawDate) ||
            RegExp(r'^(today|tomorrow|আজ|আগামীকাল)$', caseSensitive: false).hasMatch(rawDate) ||
            RegExp(r'^(শনিবার|রবিবার|সোমবার|মঙ্গলবার|বুধবার|বৃহস্পতিবার|শুক্রবার|শনি|রবি|সোম|মঙ্গল|বুধ|বৃহস্পতি|শুক্র|saturday|sunday|monday|tuesday|wednesday|thursday|friday)$',
                    caseSensitive: false)
                .hasMatch(rawDate);

        if (!isDateLike) {
          // If we encounter another section banner, stop
          if (dataRow.any((cell) => cell.contains('বিসিএস') || cell.contains('ব্যাংক') || cell.contains('তারিখ'))) {
            break;
          }
          continue;
        }

        final subjectVal = subCol != -1 && subCol < dataRow.length ? dataRow[subCol].trim() : category;

        final List<String> topicParts = [];
        for (final tc in topicCols) {
          if (tc < dataRow.length && dataRow[tc].trim().isNotEmpty) {
            topicParts.add(dataRow[tc].trim());
          }
        }
        final topicVal = topicParts.isNotEmpty ? topicParts.join('\n\n') : subjectVal;

        final durRaw = durCol != -1 && durCol < dataRow.length ? dataRow[durCol].trim() : '60';
        final startRaw = startCol != -1 && startCol < dataRow.length ? dataRow[startCol].trim() : '';
        final endRaw = endCol != -1 && endCol < dataRow.length ? dataRow[endCol].trim() : '';
        final statusRaw = statusCol != -1 && statusCol < dataRow.length ? dataRow[statusCol].trim() : 'pending';
        final notesRaw = noteCol != -1 && noteCol < dataRow.length ? dataRow[noteCol].trim() : '';

        // If subject is just a session number (e.g. '০৮ (কন্টিনিউ)', '০৯'), skip continuous summary rows if subCol has no subject
        if (subCol != -1 && RegExp(r'^\d{2}').hasMatch(subjectVal) && topicParts.isEmpty) {
          continue;
        }

        rows.add({
          'date': rawDate,
          'subject': subjectVal.isNotEmpty ? subjectVal : category,
          'topic': topicVal.isNotEmpty ? topicVal : subjectVal,
          'duration': durRaw,
          'start_time': startRaw,
          'end_time': endRaw,
          'status': statusRaw,
          'category': category,
          'notes': notesRaw,
        });
      }
    }

    debugPrint('[GoogleSheet] Smart Parsed ${rows.length} total tasks');
    return rows;
  }

  /// Fallback: standard 1-table CSV where line 0 is the header
  static List<Map<String, String>> _parseSingleTable(List<List<String>> parsedRows) {
    final List<Map<String, String>> rows = [];
    if (parsedRows.length < 2) return rows;

    // প্রথম সারি সত্যিই কলামের নাম কি না (শিরোনাম/ব্যানার বা সিলেবাস ট্র্যাকার হলে রুটিন নয়)
    final first = parsedRows.first;
    if (first.where((h) => h.trim().isNotEmpty).length < 2) return rows;
    if (first.any((h) => _doneDateHeader.hasMatch(h) || _progressHeader.hasMatch(h))) return rows;

    final headers = first.map((h) => _normalizeHeader(h)).toList();
    if (!headers.contains('subject') && !headers.contains('topic')) return rows;
    for (int i = 1; i < parsedRows.length; i++) {
      final values = parsedRows[i];
      if (values.every((v) => v.trim().isEmpty)) continue;

      final rowMap = <String, String>{};
      for (int h = 0; h < headers.length; h++) {
        final val = h < values.length ? values[h].trim() : '';
        if (headers[h].isNotEmpty) rowMap[headers[h]] = val;
      }
      if (hasTaskContent(rowMap)) rows.add(rowMap);
    }
    return rows;
  }

  /// Robust CSV Line Parser handling quotes and commas
  static List<String> _parseCsvLine(String line) {
    final List<String> result = [];
    final StringBuffer current = StringBuffer();
    bool inQuotes = false;

    for (int i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          current.write('"');
          i++; // skip escaped quote
        } else {
          inQuotes = !inQuotes;
        }
      } else if ((char == ',' || char == '\t') && !inQuotes) {
        result.add(current.toString().trim());
        current.clear();
      } else {
        current.write(char);
      }
    }
    result.add(current.toString().trim());
    return result;
  }

  /// Normalize header names to standard keys
  static String _normalizeHeader(String raw) {
    final lower = _header(raw);
    if (lower.contains('date') || lower.contains('তারিখ') || lower.contains('day') || lower.contains('বার')) {
      return 'date';
    }
    if (lower.contains('subject') || lower.contains('বিষয়') || lower.contains('course')) {
      return 'subject';
    }
    if (lower.contains('topic') || lower.contains('অধ্যায়') || lower.contains('chapter') || lower.contains('title') || lower.contains('টাস্ক')) {
      return 'topic';
    }
    if (lower.contains('start') || lower.contains('শুরু') || lower.contains('from')) {
      return 'start_time';
    }
    if (lower.contains('end') || lower.contains('শেষ') || lower.contains('to')) {
      return 'end_time';
    }
    if (lower.contains('duration') || lower.contains('সময়') || lower.contains('মিনিট') || lower.contains('min')) {
      return 'duration';
    }
    if (lower.contains('category') || lower.contains('ক্যাটাগরি') || lower.contains('type')) {
      return 'category';
    }
    if (lower.contains('note') || lower.contains('নোট') || lower.contains('comment') || lower.contains('details')) {
      return 'notes';
    }
    if (lower.contains('alarm') || lower.contains('অ্যালার্ম') || lower.contains('alert')) {
      return 'alarm';
    }
    return lower;
  }

  /// Sync parsed rows to Firestore dailyRoutines
  static Future<int> syncRowsToFirestore({
    required List<Map<String, String>> rows,
    bool replaceExisting = false,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please log in first to sync routine.');

    final firestore = FirebaseFirestore.instance;
    final now = DateTime.now();

    // Group tasks by Target Date string (yyyy-MM-dd)
    final Map<String, List<Task>> tasksByDate = {};

    for (final row in rows) {
      if (!hasTaskContent(row)) continue;
      final subject = row['subject'] ?? 'General';
      final topic = row['topic'] ?? row['title'] ?? 'Study Session';

      // Pick descriptive title
      String title;
      if (subject.isNotEmpty && subject != 'General' && subject != 'Study') {
        title = subject;
      } else if (topic.isNotEmpty) {
        title = topic.split('\n').first.trim();
      } else {
        title = 'Study Session';
      }

      // Parse target date
      final targetDate = _parseTargetDate(row['date'], now);
      final dateKey = DateFormat('yyyy-MM-dd').format(targetDate);

      // Parse start & end time
      final times = _parseStartAndEnd(row['start_time'], row['end_time'], row['duration'], targetDate);

      final statusStr = row['status']?.toLowerCase() ?? 'pending';
      final isCompleted = statusStr.contains('সম্পন্ন') || statusStr == 'completed' || statusStr == 'done';
      final duration = times['duration'] ?? 60;

      final task = Task(
        id: 'gsheet_${DateTime.now().microsecondsSinceEpoch}_${tasksByDate.length}_${title.hashCode.abs()}',
        title: title,
        subject: subject,
        topic: topic,
        startTime: times['start'],
        endTime: times['end'],
        totalDurationMinutes: duration,
        completedDurationMinutes: isCompleted ? duration : 0,
        category: row['category'] ?? 'Study',
        notes: row['notes'] ?? 'Synced from Google Sheet',
        alarmEnabled: row['alarm']?.toLowerCase() == 'yes' || row['alarm']?.toLowerCase() == 'true',
        isCompleted: isCompleted,
        status: isCompleted ? 'completed' : 'pending',
      );

      tasksByDate.putIfAbsent(dateKey, () => []).add(task);
    }

    if (tasksByDate.isEmpty) {
      throw Exception('No valid routine tasks found in the Google Sheet.');
    }

    int totalImported = 0;

    // Save to Firestore
    for (final entry in tasksByDate.entries) {
      final dateStr = entry.key;
      final newTasks = entry.value;

      final docRef = firestore
          .collection('users')
          .doc(user.uid)
          .collection('dailyRoutines')
          .doc(dateStr);

      final docSnap = await docRef.get();

      List<Task> finalTaskList = [];

      if (docSnap.exists) {
        final existingRoutine = DailyRoutine.fromMap(docSnap.data()!, docSnap.id);
        final cleanedExisting = existingRoutine.tasks.where((t) {
          // আগের ভুল ইমপোর্টের ফাঁকা "Study Session" টাস্ক মুছে ফেলা
          if (t.id.startsWith('gsheet_') && (t.title == 'Study Session' || t.title.isEmpty)) {
            return false;
          }
          // Replace মোডে শুধু আগের শিট-ইমপোর্টেড টাস্ক সরানো হবে, হাতে লেখা টাস্ক থাকবে
          if (replaceExisting && t.id.startsWith('gsheet_')) {
            return false;
          }
          return true;
        }).toList();

        finalTaskList.addAll(cleanedExisting);

        // একই টাস্ক দ্বিতীয়বার যোগ না করা (একই নাম + একই শুরুর সময়)
        String key(Task t) =>
            '${t.title.trim().toLowerCase()}|${(t.topic ?? '').trim().toLowerCase()}|${t.startTime?.hour}:${t.startTime?.minute}';
        final existingKeys = cleanedExisting.map(key).toSet();
        for (final t in newTasks) {
          if (existingKeys.add(key(t))) finalTaskList.add(t);
        }
      } else {
        // নতুন দিনেও শিটের ভেতরের ডুপ্লিকেট সারি বাদ দেওয়া
        final seen = <String>{};
        for (final t in newTasks) {
          final k = '${t.title.trim().toLowerCase()}|${(t.topic ?? '').trim().toLowerCase()}|${t.startTime?.hour}:${t.startTime?.minute}';
          if (seen.add(k)) finalTaskList.add(t);
        }
      }

      final routineDate = DateFormat('yyyy-MM-dd').parse(dateStr);
      final routine = DailyRoutine(
        id: dateStr,
        userId: user.uid,
        date: routineDate,
        tasks: finalTaskList,
      );

      await docRef.set(routine.toMap(), SetOptions(merge: true));
      totalImported += finalTaskList.where((t) => newTasks.contains(t)).length;
    }

    return totalImported;
  }

  /// Add a single Task into the user's Firestore Daily Routine
  static Future<void> addSingleTaskToRoutine({
    required Task task,
    DateTime? targetDate,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please log in first to save task.');

    final firestore = FirebaseFirestore.instance;
    final date = targetDate ?? task.startTime ?? DateTime.now();
    final dateStr = DateFormat('yyyy-MM-dd').format(date);

    final docRef = firestore
        .collection('users')
        .doc(user.uid)
        .collection('dailyRoutines')
        .doc(dateStr);

    final docSnap = await docRef.get();
    List<Task> currentTasks = [];

    if (docSnap.exists && docSnap.data() != null) {
      final existingRoutine = DailyRoutine.fromMap(docSnap.data()!, docSnap.id);
      currentTasks = List.from(existingRoutine.tasks);
    }

    // Replace if same ID, or append
    final idx = currentTasks.indexWhere((t) => t.id == task.id);
    if (idx >= 0) {
      currentTasks[idx] = task;
    } else {
      currentTasks.add(task);
    }

    final routine = DailyRoutine(
      id: dateStr,
      userId: user.uid,
      date: date,
      tasks: currentTasks,
    );

    await docRef.set(routine.toMap(), SetOptions(merge: true));

    // Also save to tasks collection for cross-screen visibility
    try {
      await firestore
          .collection('users')
          .doc(user.uid)
          .collection('tasks')
          .doc(task.id)
          .set(task.toMap(), SetOptions(merge: true));
    } catch (_) {}
  }

  /// Public helper to parse target date from sheet string
  static DateTime parseTargetDate(String? dateStr, [DateTime? fallback]) {
    return _parseTargetDate(dateStr, fallback ?? DateTime.now());
  }

  /// Helper: Parse Target Date
  static DateTime _parseTargetDate(String? dateStr, DateTime fallback) {
    if (dateStr == null || dateStr.trim().isEmpty) return fallback;

    final trimmed = dateStr.trim().toLowerCase();
    if (trimmed == 'today' || trimmed == 'আজ') return fallback;
    if (trimmed == 'tomorrow' || trimmed == 'আগামীকাল') {
      return fallback.add(const Duration(days: 1));
    }

    // Try standard formats
    final formats = [
      'yyyy-MM-dd',
      'dd-MM-yyyy',
      'dd/MM/yyyy',
      'MM/dd/yyyy',
      'd/M/yyyy',
      'd-M-yyyy',
    ];

    for (final f in formats) {
      try {
        return DateFormat(f).parseStrict(dateStr.trim());
      } catch (_) {}
    }

    // Try Day names (e.g. Saturday, Sunday)
    final daysOfWeek = {
      'monday': 1, 'সোম': 1, 'সোমবার': 1,
      'tuesday': 2, 'মঙ্গল': 2, 'মঙ্গলবার': 2,
      'wednesday': 3, 'বুধ': 3, 'বুধবার': 3,
      'thursday': 4, 'বৃহস্পতি': 4, 'বৃহস্পতিবার': 4,
      'friday': 5, 'শুক্র': 5, 'শুক্রবার': 5,
      'saturday': 6, 'শনি': 6, 'শনিবার': 6,
      'sunday': 7, 'রবি': 7, 'রবিবার': 7,
    };

    if (daysOfWeek.containsKey(trimmed)) {
      final targetWeekday = daysOfWeek[trimmed]!;
      int diff = targetWeekday - fallback.weekday;
      if (diff < 0) diff += 7; // next upcoming day
      return fallback.add(Duration(days: diff));
    }

    return fallback;
  }

  /// Helper: Parse Start, End & Duration
  static Map<String, dynamic> _parseStartAndEnd(
    String? startStr,
    String? endStr,
    String? durationStr,
    DateTime baseDate,
  ) {
    DateTime? start;
    DateTime? end;
    int durationMinutes = 60;

    if (startStr != null && startStr.isNotEmpty) {
      start = _parseTimeOnDate(startStr, baseDate);
    }

    if (endStr != null && endStr.isNotEmpty) {
      end = _parseTimeOnDate(endStr, baseDate);
    }

    if (durationStr != null && durationStr.isNotEmpty) {
      final parsedDouble = double.tryParse(durationStr.replaceAll(RegExp(r'[^0-9.]'), ''));
      if (parsedDouble != null && parsedDouble > 0) {
        if (parsedDouble <= 12) {
          // Duration provided in hours (e.g. 1.5, 2.0, 2.5)
          durationMinutes = (parsedDouble * 60).round();
        } else {
          durationMinutes = parsedDouble.round();
        }
      }
    }

    if (start != null && end != null) {
      durationMinutes = end.difference(start).inMinutes;
      if (durationMinutes <= 0) durationMinutes = 60;
    } else if (start != null && end == null) {
      end = start.add(Duration(minutes: durationMinutes));
    }

    return {
      'start': start,
      'end': end,
      'duration': durationMinutes,
    };
  }

  /// Helper: Parse time string (e.g. "08:00 PM", "20:00", "8:30")
  static DateTime? _parseTimeOnDate(String timeStr, DateTime baseDate) {
    final clean = timeStr.trim().toUpperCase();
    final timeFormats = [
      'hh:mm a',
      'h:mm a',
      'hh:mma',
      'h:mma',
      'HH:mm',
      'H:mm',
    ];

    for (final tf in timeFormats) {
      try {
        final parsedTime = DateFormat(tf).parseStrict(clean);
        return DateTime(
          baseDate.year,
          baseDate.month,
          baseDate.day,
          parsedTime.hour,
          parsedTime.minute,
        );
      } catch (_) {}
    }
    return null;
  }

  /// Generate sample demo CSV for quick preview and testing
  static String generateSampleCsv() {
    return '''Date,Subject,Topic,Start Time,End Time,Duration,Category,Notes
Today,Physics,Vector & Motion,08:00 AM,09:30 AM,90,Study,Practice vector problems from Chapter 2
Today,Mathematics,Calculus Integration,10:00 AM,11:30 AM,90,Math,Exercise 9.1 to 9.3
Today,English,Vocabulary & Grammar,03:00 PM,04:00 PM,60,Language,Memorize 20 new GRE words
Today,Biology,Genetics & Heredity,07:00 PM,08:30 PM,90,Science,Review Mendel laws
Today,Islamic Studies,Surah Al-Mulk Revision,09:00 PM,09:30 PM,30,Islamic,Recite with Tafseer
''';
  }
}
