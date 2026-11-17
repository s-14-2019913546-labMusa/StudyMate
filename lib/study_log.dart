import 'quick_add_task.dart';
import 'routine_intent.dart';

/// বটে লেখা "এখন ২ ঘণ্টা ইংরেজি পড়লাম - শেষ" থেকে পড়ার একটা লগ।
class StudyLogEntry {
  final String subject;
  final String topic;
  final int minutes;

  /// 'শেষ' | 'আংশিক' | 'হয়নি'
  final String status;
  final DateTime start;
  final DateTime end;
  final String raw;

  const StudyLogEntry({
    required this.subject,
    required this.topic,
    required this.minutes,
    required this.status,
    required this.start,
    required this.end,
    required this.raw,
  });

  bool get done => status == StudyLogParser.statusDone;

  Map<String, dynamic> toJson() => {
        'subject': subject,
        'topic': topic,
        'minutes': minutes,
        'status': status,
        'start': start.millisecondsSinceEpoch,
        'end': end.millisecondsSinceEpoch,
        'raw': raw,
      };

  factory StudyLogEntry.fromJson(Map<String, dynamic> j) => StudyLogEntry(
        subject: j['subject'] as String? ?? '',
        topic: j['topic'] as String? ?? '',
        minutes: (j['minutes'] as num?)?.toInt() ?? 0,
        status: j['status'] as String? ?? StudyLogParser.statusDone,
        start: DateTime.fromMillisecondsSinceEpoch(j['start'] as int),
        end: DateTime.fromMillisecondsSinceEpoch(j['end'] as int),
        raw: j['raw'] as String? ?? '',
      );

  @override
  String toString() => 'StudyLogEntry($subject | $topic | $minutes min | $status | $start)';
}

/// বটে লেখা শিট-সংক্রান্ত আদেশ
enum SheetCommandType {
  routineFromSheet, // শিট থেকে কালকের রুটিন বসাও
  markInSheet, // ইংরেজি শেষ / শিটে গণিত শেষ লিখো
  chooseLogSheet, // লগ শিট বদলাও
  todayLog, // আজ কত পড়লাম
}

class SheetCommand {
  final SheetCommandType type;

  /// routineFromSheet: কত দিন পরের (০ = আজ); [days] দিন ধরে
  final int dayOffset;
  final int days;

  /// markInSheet: কোন বিষয়, কী অবস্থা
  final String subject;
  final String status;

  const SheetCommand(this.type, {this.dayOffset = 0, this.days = 1, this.subject = '', this.status = ''});

  @override
  String toString() => 'SheetCommand($type, +$dayOffset x$days, "$subject", $status)';
}

/// অফলাইন নিয়মে বোঝে, ইন্টারনেট বা টাকা লাগে না।
class StudyLogParser {
  static const statusDone = 'শেষ';
  static const statusPartial = 'আংশিক';
  static const statusNotDone = 'হয়নি';

  /// ড়/ঢ়/য় দুইভাবে লেখা যায়: এক রকম (ভাঙা রূপ) করে নেওয়া
  static String _n(String s) => s.replaceAll('ড়', 'ড়').replaceAll('ঢ়', 'ঢ়').replaceAll('য়', 'য়');

  static const _bnDigits = '০১২৩৪৫৬৭৮৯';
  static String _digits(String s) {
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = _bnDigits.indexOf(ch);
      b.write(i >= 0 ? '$i' : ch);
    }
    return b.toString();
  }

  static String _prep(String input) => _digits(_n(input)).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static RegExp _re(String pattern) => RegExp(_n(pattern), caseSensitive: false);

  // বাংলা অক্ষরের আগে/পরে না থাকলে (শব্দের মাঝখানে মিল এড়াতে)
  static const _b = '[ঀ-৿a-z]';
  static RegExp _word(String alts) => _re('(?<!$_b)(?:$alts)(?!$_b)');

  static final _pastStudy = _re(
      r'(পড়লাম|পড়েছি|পড়েছিলাম|পড়ছিলাম|পড়া হয়েছে|পড়া হলো|পড়া শেষ|শেষ করলাম|শেষ করেছি|করলাম|করেছি|করেছিলাম|দিলাম|studied|i read|have read|did|finished|completed|porlam|porechi|porsi|korlam|korechi)');
  static final _doneWord = _word(r'শেষ|সম্পূর্ণ|সম্পন্ন|কমপ্লিট|done|complete|completed|finished|finish|sesh|shesh');
  static final _partialWord = _re(r'(অর্ধেক|আংশিক|কিছুটা|কিছু বাকি|অসম্পূর্ণ|half|partial|partly|ordhek)');
  static final _notDoneWord = _re(r'(হয়নি|হয় নি|হলো না|পারিনি|পারি নি|not done|couldn.?t)');
  static final _yesterday = _word(r'গতকাল|গতকালকে|yesterday|কালকে|কাল|gotokal|kal');
  static final _futureVerb = _re(r'(পড়ব|পড়বো|করব|করবো|দাও|সরাও|পিছাও|বসাও|যোগ কর|will|plan)');

  // সময়ের পরিমাণ
  static const _hourW = r'(?:ঘণ্টা|ঘন্টা|hours?|hrs?|h|ghonta)';
  static const _minW = r'(?:মিনিট|মিঃ|minutes?|mins?|m|minit)';
  static final _hourRe = _re('(\\d+(?:\\.\\d+)?)\\s*$_hourW(?![a-z])');
  static final _minRe = _re('(\\d+)\\s*$_minW(?![a-z])');

  static const _numWords = {
    'এক': 1, 'একটা': 1, 'দুই': 2, 'দু': 2, 'তিন': 3, 'চার': 4, 'পাঁচ': 5, 'ছয়': 6, 'সাত': 7, 'আট': 8,
    'নয়': 9, 'দশ': 10, 'পনের': 15, 'পনেরো': 15, 'বিশ': 20, 'পঁচিশ': 25, 'ত্রিশ': 30, 'চল্লিশ': 40, 'পঁয়তাল্লিশ': 45, 'পঞ্চাশ': 50,
    'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6,
  };

  /// কথায় লেখা সময় → অঙ্ক: দেড় ঘণ্টা, আড়াই ঘণ্টা, আধা ঘণ্টা, সাড়ে ২ ঘণ্টা, দুই ঘণ্টা
  static String _wordsToNumbers(String s) {
    var t = s
        .replaceAll(_re('(আধা|আধ)\\s*$_hourW'), '30 মিনিট')
        .replaceAll(_re(r'half an? hour'), '30 min')
        .replaceAll(_re(r'an hour'), '1 hour')
        .replaceAll(_re('দেড়\\s*$_hourW'), '1.5 ঘণ্টা')
        .replaceAll(_re('আড়াই\\s*$_hourW'), '2.5 ঘণ্টা');
    t = t.replaceAllMapped(_re('সাড়ে\\s*(\\d+)\\s*$_hourW'), (m) => '${int.parse(m.group(1)!) + 0.5} ঘণ্টা');
    for (final e in _numWords.entries) {
      t = t.replaceAll(_re('(?<!$_b)${e.key}\\s*(?=$_hourW|$_minW)'), '${e.value} ');
    }
    return t;
  }

  /// লেখার মধ্যে মোট কত মিনিট (১ ঘণ্টা ৩০ মিনিট = ৯০)
  static int minutesIn(String text) {
    final t = _wordsToNumbers(_prep(text));
    var total = 0.0;
    for (final m in _hourRe.allMatches(t)) {
      total += double.parse(m.group(1)!) * 60;
    }
    for (final m in _minRe.allMatches(t)) {
      total += int.parse(m.group(1)!);
    }
    return total.round();
  }

  /// "এখন ২ ঘণ্টা ইংরেজি পড়লাম - শেষ" → লগ। পড়ার কথা না হলে null।
  static StudyLogEntry? parse(String input, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final text = _prep(input);
    if (text.isEmpty || text.startsWith('/')) return null;

    final explicitLog = text.startsWith(_n('লগ')) || text.startsWith('log');
    final past = _pastStudy.hasMatch(text);
    if (!explicitLog && !past) return null;
    if (!explicitLog && _futureVerb.hasMatch(text) && !past) return null;

    // সময়: পরিমাণ, নাহলে "৮টা থেকে ১০টা"
    var minutes = minutesIn(text);
    final qp = QuickTaskParser.parse(input);
    final hasRange = RegExp(_n(r'(থেকে|হতে|to|till|-|–)')).hasMatch(text) && qp.timeFound && qp.minutes > 0;
    if (minutes == 0 && hasRange) minutes = qp.minutes;
    if (minutes <= 0) return null; // কতক্ষণ পড়েছেন না বললে লগ নয় (তখন "ইংরেজি শেষ" আলাদা আদেশ)
    minutes = minutes.clamp(1, 16 * 60);

    // দিন: অতীতের কথায় "কাল" = গতকাল
    final yesterday = _yesterday.hasMatch(text);
    final baseDay = DateTime(clock.year, clock.month, clock.day).subtract(Duration(days: yesterday ? 1 : 0));
    DateTime start;
    DateTime end;
    if (qp.timeFound) {
      start = DateTime(baseDay.year, baseDay.month, baseDay.day, qp.start.hour, qp.start.minute);
      end = start.add(Duration(minutes: minutes));
    } else if (yesterday) {
      end = DateTime(baseDay.year, baseDay.month, baseDay.day, 21);
      start = end.subtract(Duration(minutes: minutes));
    } else {
      end = clock;
      start = clock.subtract(Duration(minutes: minutes));
    }

    final status = _notDoneWord.hasMatch(text)
        ? statusNotDone
        : _partialWord.hasMatch(text)
            ? statusPartial
            : statusDone;

    final (subject, topic) = _subjectAndTopic(text);
    if (subject.isEmpty) return null;
    return StudyLogEntry(
      subject: subject,
      topic: topic,
      minutes: minutes,
      status: status,
      start: start,
      end: end,
      raw: input.trim(),
    );
  }

  // লগের লেখা থেকে যা বাদ দিয়ে বিষয়/টপিক থাকে
  static final _strip = <RegExp>[
    _re('(\\d+(?:\\.\\d+)?)\\s*$_hourW(?![a-z])'),
    _re('(\\d+)\\s*$_minW(?![a-z])'),
    // ঘড়ির সময় (৮টা, 7:30pm, ৮টা থেকে ১০টা) — শুধু টা/am/pm বা ":" থাকলে, যাতে "অধ্যায় 3" না মোছে
    _re(r'(সকাল|ভোর|দুপুর|বিকাল|বিকেল|সন্ধ্যা|রাত|রাতে|সকালে|দুপুরে|বিকালে|সন্ধ্যায়|morning|evening|night|afternoon)?\s*(?:\d{1,2}[:.]\d{2}\s*(?:am|pm)?|\d{1,2}\s*(?:টায়|টাতে|টার|টা|am|pm))\s*(থেকে|হতে|to|till|পর্যন্ত)?'),
    _word(r'সকালে|দুপুরে|বিকালে|বিকেলে|সন্ধ্যায়|রাতে|morning|evening|night|tonight'),
    _re(r'(পড়লাম|পড়েছি|পড়েছিলাম|পড়ছিলাম|পড়া হয়েছে|পড়া হলো|পড়া শেষ|শেষ করলাম|শেষ করেছি|করলাম|করেছি|করেছিলাম|দিলাম|studied|i read|have read|finished|completed|porlam|porechi|porsi|korlam|korechi)'),
    _word(r'did|done|complete|finish|পড়া|পড়ে|study|পড়াশোনা|পড়াশুনা'),
    _re(r'(অর্ধেক|আংশিক|কিছুটা|কিছু বাকি|অসম্পূর্ণ|half|partial|partly|ordhek|হয়নি|হয় নি|হলো না|পারিনি|পারি নি|not done)'),
    _word(r'শেষ|সম্পূর্ণ|সম্পন্ন|কমপ্লিট|sesh|shesh|হয়েছে|হলো|হল|হয়েছে'),
    _word(r'এখন|এইমাত্র|মাত্র|আজ|আজকে|আজকের|today|now|just|গতকাল|গতকালকে|কালকে|কাল|yesterday|i|আমি|টানা|মোট|ধরে|ধরে|প্রায়|about|for|লগ|log|থেকে|পর্যন্ত|of|in|on|the|and'),
  ];

  static (String, String) _subjectAndTopic(String text) {
    var t = _wordsToNumbers(text);
    // "টপিক:" / "অধ্যায়" = এরপর টপিক
    t = t.replaceAll(_re(r'(টপিক|topic|chapter|বিষয়বস্তু)\s*[:\-–]?'), ' | ');
    for (final r in _strip) {
      t = t.replaceAll(r, ' ');
    }
    final parts = t
        .split(RegExp(r'[|,;:\-–—/]+'))
        .map((p) => p.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((p) => p.isNotEmpty && RegExp('[ঀ-৿a-z0-9]').hasMatch(p))
        .toList();
    if (parts.isEmpty) return ('', '');

    String clean(String s) => s.replaceAll(_re(r'(টাকে|টা|টি|এর)$'), '').trim();

    if (parts.length >= 2) return (clean(parts.first), parts.skip(1).join(', '));

    // এক টুকরো: শুরুর জানা বিষয়টা বিষয়, বাকিটা টপিক
    final one = parts.first;
    final words = one.split(' ');
    for (var n = words.length; n >= 1; n--) {
      final head = words.take(n).join(' ');
      final cleaned = clean(head);
      if (RoutineIntentParser.knownSubjectWords.any((w) => _n(w.toLowerCase()) == cleaned)) {
        return (cleaned, words.skip(n).join(' ').trim());
      }
    }
    return (clean(one), '');
  }

  // ---------------- শিটের আদেশ ----------------
  static final _sheetWord = _re(r'(শিট থেকে|sheet theke|শিটের|শিটে|শিটটা|শিট|শীটের|শীটে|শীট|sheet)');
  static final _routineWord = _re(r'(রুটিন|routine|rutin|টাস্ক|task|প্ল্যান|plan)');
  static final _setWord = _re(r'(বসাও|বসান|সেট|set|আনো|আনুন|নাও|নিন|দাও|import|load|sync|সিংক|বসিয়ে)');
  static final _weekWord = _re(r'(সপ্তাহ|সপ্তাহের|week|weekly|৭ দিন|7 দিন|7 days)');
  static final _dayAfter = _word(r'পরশু|পরশুর|day after tomorrow|porshu');
  static final _tomorrow = _word(r'কাল|কালকে|কালকের|আগামীকাল|আগামীকালের|tomorrow|kalke|kalker');
  static final _logSheetChange = _re(r'(লগ|log)\s*(শিট|শীট|sheet)?\s*(বদলাও|বদলান|বদল|change|সেট|set|বাছাই|choose|কোনটা|কোথায়|where)');
  static final _todayLogQ = _re(
      r'(আজ|আজকে|today).{0,12}(কত|how much).{0,12}(পড়|study|studied)|(আজকের|today.?s)\s*(লগ|log)|(পড়ার|study)\s*(লগ|log)\s*(দেখাও|দেখি|show)');
  static final _writeVerb = _re(r'(লিখো|লিখে দাও|লিখুন|লেখো|লিখ|দাগাও|মার্ক|mark|write|update|আপডেট|বসাও|দাও|করো|করে দাও)');

  static SheetCommand? parseSheetCommand(String input) {
    final text = _prep(input);
    if (text.isEmpty || text.startsWith('/')) return null;

    if (_logSheetChange.hasMatch(text)) return const SheetCommand(SheetCommandType.chooseLogSheet);
    if (_todayLogQ.hasMatch(text)) return const SheetCommand(SheetCommandType.todayLog);

    final mentionsSheet = _sheetWord.hasMatch(text);
    if (mentionsSheet && _routineWord.hasMatch(text) && (_setWord.hasMatch(text) || text.contains(_n('থেকে')) || text.contains('from'))) {
      if (_weekWord.hasMatch(text)) return const SheetCommand(SheetCommandType.routineFromSheet, dayOffset: 0, days: 7);
      final off = _dayAfter.hasMatch(text) ? 2 : (_tomorrow.hasMatch(text) ? 1 : 0);
      return SheetCommand(SheetCommandType.routineFromSheet, dayOffset: off);
    }

    // "ইংরেজি শেষ" / "শিটে গণিত শেষ লিখো" / "গণিত অর্ধেক হয়েছে"
    if (minutesIn(text) > 0) return null; // সময় থাকলে সেটা লগ
    final status = _notDoneWord.hasMatch(text)
        ? statusNotDone
        : _partialWord.hasMatch(text)
            ? statusPartial
            : (_doneWord.hasMatch(text) ? statusDone : '');
    if (status.isEmpty) return null;
    if (!mentionsSheet && text.split(' ').length > 6) return null; // লম্বা সাধারণ কথা নয়
    if (_futureVerb.hasMatch(text) && !_writeVerb.hasMatch(text)) return null;
    var t = text.replaceAll(_sheetWord, ' ').replaceAll(_writeVerb, ' ').replaceAll(_re(r'(অবস্থা|status|এ|তে|এর)(?![ঀ-৿a-z])'), ' ');
    final (subject, _) = _subjectAndTopic(t);
    if (subject.isEmpty) return null;
    return SheetCommand(SheetCommandType.markInSheet, subject: subject, status: status);
  }
}
