import 'quick_add_task.dart';

/// বটে লেখা অ্যাপ-নিয়ন্ত্রণের আদেশ (রুটিন, ঘুম, শিট, সেটিংস, ইসলামিক/অভিধান/খবর, রিমাইন্ডার, সোশ্যাল)।
/// সব অফলাইন নিয়মে বোঝা হয়; কাজটা করে bot_app_control.dart।
enum BotCmd {
  // ১১ রিমাইন্ডার
  reminderAdd, reminderList, reminderCancel,
  // ১ রুটিন
  taskStart, weeklyAdd, weeklyRemove, taskAlarm, taskTopic, pastSummary,
  // ৩ ঘুম
  sleepSet, alarmSet, alarmOff, sleepNow, sleepWake, sleepHistory,
  // ৮ শিট
  sheetMode, openSheet,
  // ৯ সেটিংস
  setLanguage, setTheme, textSize, nightlySummary, focusScreen, sound, vibration,
  // ১০
  nextPrayer, prayerReminder, dictionary, news,
  // ১২ সোশ্যাল
  sendMessage, myRank, unread, friendRequests, forumAsk, openStudyRoom,
}

class BotCommand {
  final BotCmd type;
  final String subject; // কোন টাস্ক/বন্ধু/শব্দ/নামাজ
  final String text; // রিমাইন্ডার/মেসেজ/টপিকের লেখা
  final String value; // মোড/থিম/ভাষা ইত্যাদি
  final DateTime? at; // রিমাইন্ডার/ঘুম/অ্যালার্মের সময়
  final DateTime? at2; // ঘুমের ক্ষেত্রে ওঠার সময়
  final int n; // মিনিট/দিন ইত্যাদি
  final List<int> weekdays; // DateTime.monday..sunday
  final bool flag; // চালু (true) / বন্ধ (false)
  final String raw;

  const BotCommand(this.type,
      {this.subject = '', this.text = '', this.value = '', this.at, this.at2, this.n = 0, this.weekdays = const [], this.flag = true, this.raw = ''});

  @override
  String toString() => 'BotCommand($type, s="$subject", t="$text", v="$value", at=$at, at2=$at2, n=$n, wd=$weekdays, flag=$flag)';
}

class BotCommandParser {
  // ---------- লেখা এক রকম করা ----------
  static String n(String s) => s.replaceAll('ড়', 'ড়').replaceAll('ঢ়', 'ঢ়').replaceAll('য়', 'য়');
  static const _bnDigits = '০১২৩৪৫৬৭৮৯';
  static String digits(String s) {
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = _bnDigits.indexOf(ch);
      b.write(i >= 0 ? '$i' : ch);
    }
    return b.toString();
  }

  static String prep(String s) => digits(n(s)).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Banglish (ইংরেজি অক্ষরে বাংলা) → বাংলা শব্দ, যাতে বট বোঝে:
  /// "kal k sokal 7tay english porbo" → "কাল সকাল 7টায় english পড়ব"।
  /// লেখায় বাংলা অক্ষর থাকলে বা সাধারণ ইংরেজি হলে যেমন আছে তেমন রাখে।
  static String banglish(String input) {
    if (RegExp('[ঀ-৿]').hasMatch(input)) return input;
    final markers = RegExp(r'\b(porbo|porbi|porlam|porechi|korbo|korlam|kal|kalke|sokal|sokale|bikal|bikale|rat|rate|raat|ghonta|ghanta|\d+\s*(tay|tai|ta|tar)|dao|koro|ekhon|ajke|aj|mone|ghumabo|uthbo|sesh|shesh|baad|bad|sorao|pichao)\b',
        caseSensitive: false);
    if (!markers.hasMatch(input)) return input;
    var s = ' ${input.toLowerCase()} ';
    const map = {
      r'\b(ki|kii)\s+(porbo|pori)\b': 'কী পড়ব', // "porbo"-র আগে
      r'\b(kalke|kal|agamikal)\b': 'কাল',
      r'\b(porshu|porshudin)\b': 'পরশু',
      r'\b(ajke|aj)\b': 'আজ',
      r'\b(ekhon|akhon)\b': 'এখন',
      r'\b(vor|bhor)\b': 'ভোর',
      r'\b(sokale|sokal|shokal)\b': 'সকাল',
      r'\b(dupure|dupur)\b': 'দুপুর',
      r'\b(bikale|bikal|bikel|bikele)\b': 'বিকাল',
      r'\b(sondhay|sondha|sondhya|shondha)\b': 'সন্ধ্যা',
      r'\b(rate|raat|rat|rattre)\b': 'রাত',
      r'\b(ghontar|ghonta|ghanta)\b': 'ঘণ্টা',
      r'\b(minuter|minit)\b': 'মিনিট',
      r'\b(porbo|porbi|porte|pori)\b': 'পড়ব',
      r'\b(porlam|porechi|porsi|porchi)\b': 'পড়লাম',
      r'\b(korbo)\b': 'করব',
      r'\b(sesh|shesh)\b': 'শেষ',
      r'\b(baad|bad)\s+(dao|daw|de)\b': 'বাদ দাও',
      r'\b(sorao|soraw)\b': 'সরাও',
      r'\b(pichao|pechao)\b': 'পিছাও',
      r'\bmone\s+(koriye|koraye|kore)\s+(dio|diyo|diba|dibe|dao)\b': 'মনে করিয়ে দিও',
      r'\bmone\s+(koraba|korabe)\b': 'মনে করাবে',
      r'\b(ghumabo|ghumaw|ghumabo)\b': 'ঘুমাব',
      r'\b(uthbo|utbo)\b': 'উঠব',
      r'\b(alarm|alarom|elarm)\b': 'অ্যালার্ম',
      r'\s(k|ke)\s': ' ',
    };
    for (final e in map.entries) {
      s = s.replaceAll(RegExp(e.key, caseSensitive: false), ' ${e.value} ');
    }
    s = s.replaceAllMapped(RegExp(r'(\d{1,2})(?::(\d{2}))?\s*(tay|tai|tar|ta)\b'), (m) => ' ${m.group(1)}${m.group(2) != null ? ':${m.group(2)}' : ''}টায় ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
  static RegExp re(String p) => RegExp(n(p), caseSensitive: false);
  static const _b = '[ঀ-৿a-z]';
  static RegExp word(String alts) => re('(?<!$_b)(?:$alts)(?!$_b)');

  // ---------- সময় ----------
  static const _period = r'(ভোর|সকাল|দুপুর|বিকাল|বিকেল|সন্ধ্যা|রাত|সকালে|দুপুরে|বিকালে|বিকেলে|সন্ধ্যায়|রাতে|morning|noon|afternoon|evening|night)';
  static final _clockRe = re('(?:$_period\\s*)?(\\d{1,2})(?:[:.](\\d{2}))?\\s*(টায়|টাতে|টার|টা|am|pm|a\\.m\\.|p\\.m\\.)?');

  /// লেখার প্রথম ঘড়ির সময় → (ঘণ্টা, মিনিট)। [bias]: 'am' | 'pm' | 'bed' — সকাল/রাত না বললে কী ধরব।
  static (int, int)? clock(String text, {String bias = 'am'}) {
    for (final m in _clockRe.allMatches(prep(text))) {
      final period = m.group(1);
      final marker = m.group(4);
      final hasColon = m.group(3) != null;
      if (period == null && marker == null && !hasColon) continue; // শুধু সংখ্যা ("২ ঘণ্টা") সময় নয়
      var h = int.parse(m.group(2)!);
      final min = int.tryParse(m.group(3) ?? '0') ?? 0;
      if (h > 23 || min > 59) continue;
      final p = (marker ?? '').replaceAll('.', '');
      if (p == 'pm' && h < 12) h += 12;
      if (p == 'am' && h == 12) h = 0;
      if (p != 'am' && p != 'pm' && h <= 12) {
        final pr = period ?? '';
        if (RegExp(n('(রাত|সন্ধ্যা|বিকাল|বিকেল|night|evening|afternoon)')).hasMatch(pr)) {
          if (!(pr.contains(n('রাত')) || pr.contains('night')) || h >= 6) {
            if (h < 12) h += 12;
          } else if (h == 12) {
            h = 0; // রাত ১২টা
          }
        } else if (RegExp(n('(দুপুর|noon)')).hasMatch(pr)) {
          if (h < 5) h += 12;
        } else if (pr.isEmpty) {
          if (bias == 'pm' && h < 12) h += 12;
          if (bias == 'bed' && h >= 6 && h < 12) h += 12; // "১১টায় ঘুমাব" = রাত ১১টা
        }
      }
      return (h % 24, min);
    }
    return null;
  }

  /// আজ/কাল থেকে ঘড়ির সময়ের পরের প্রথম মুহূর্ত
  static DateTime nextAt(DateTime now, int h, int m, {int dayOffset = 0}) {
    var t = DateTime(now.year, now.month, now.day + dayOffset, h, m);
    if (dayOffset == 0 && !t.isAfter(now)) t = t.add(const Duration(days: 1));
    return t;
  }

  static final _tomorrow = word('কাল|কালকে|আগামীকাল|tomorrow|kal');
  static final _dayAfter = word('পরশু|day after tomorrow');

  // ---------- দিনের নাম ----------
  static final Map<RegExp, int> _weekdayWords = {
    word('শনিবার|শনিবারের|শনি|saturday|sat'): DateTime.saturday,
    word('রবিবার|রবিবারের|রবি|sunday|sun'): DateTime.sunday,
    word('সোমবার|সোমবারের|সোম|monday|mon'): DateTime.monday,
    word('মঙ্গলবার|মঙ্গলবারের|মঙ্গল|tuesday|tue'): DateTime.tuesday,
    word('বুধবার|বুধবারের|বুধ|wednesday|wed'): DateTime.wednesday,
    word('বৃহস্পতিবার|বৃহস্পতিবারের|বৃহস্পতি|thursday|thu'): DateTime.thursday,
    word('শুক্রবার|শুক্রবারের|শুক্র|friday|fri'): DateTime.friday,
  };
  static List<int> weekdaysIn(String text) {
    final t = prep(text);
    if (re(r'(প্রতিদিন|রোজ|every\s*day|daily)').hasMatch(t)) return const [1, 2, 3, 4, 5, 6, 7];
    return [for (final e in _weekdayWords.entries) if (e.key.hasMatch(t)) e.value];
  }

  // ---------- বিষয় আলাদা করা ----------
  static String _clean(String s, List<RegExp> remove) {
    var t = s;
    for (final r in remove) {
      t = t.replaceAll(r, ' ');
    }
    t = t.replaceAll(RegExp(r'[,;:।!?.]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.replaceAll(re(r'(টাকে|টার|টা|টি|এর|কে|ের|র)$'), '').trim();
  }

  // ================= মূল =================
  static BotCommand? parse(String input, {DateTime? now}) {
    final clockNow = now ?? DateTime.now();
    final t = prep(input);
    if (t.isEmpty || t.startsWith('/')) return null;

    return _reminder(input, t, clockNow) ??
        _sleep(input, t, clockNow) ??
        _settings(input, t) ??
        _info(input, t) ??
        _social(input, t) ??
        _sheet(input, t) ??
        _routine(input, t, clockNow);
  }

  // ---------- ১১ রিমাইন্ডার ----------
  static final _remindWord = re(r'(মনে করিয়ে দিও|মনে করিয়ে দিবে|মনে করিয়ে দিবা|মনে করিয়ে দিও|মনে করিয়ে দাও|মনে করিয়ে দিন|মনে করাবে|মনে করাবা|মনে করিও|মনে করিয়ে|রিমাইন্ডার দাও|রিমাইন্ড|remind me|reminder|remind)');
  static final _relRe = re(r'(\d+(?:\.\d+)?)\s*(মিনিট|মিঃ|min|mins|minutes?|ঘণ্টা|ঘন্টা|hours?|hrs?|h)\s*(পরে|পর|later|after)?|(?:in|after)\s*(\d+(?:\.\d+)?)\s*(min|mins|minutes?|hours?|hrs?)');

  static BotCommand? _reminder(String raw, String t, DateTime now) {
    final list = re(r'(রিমাইন্ডার|reminders?)\s*(গুলো|গুলি)?\s*(দেখাও|দেখি|লিস্ট|তালিকা|list|show|কী কী|কি কি)');
    if (list.hasMatch(t)) return BotCommand(BotCmd.reminderList, raw: raw);
    final cancel = re(r'(রিমাইন্ডার|reminders?).{0,10}(বাদ|বাতিল|মুছ|cancel|delete|remove|বন্ধ)');
    if (cancel.hasMatch(t)) return BotCommand(BotCmd.reminderCancel, raw: raw);
    if (!_remindWord.hasMatch(t)) return null;
    // "আসরের ১০ মিনিট আগে মনে করিয়ে দিও" = নামাজের রিমাইন্ডার (নিচে আলাদা)
    if (prayerIn(t) != null || re(r'(নামাজ|নামায|সালাত|prayer|namaz|ওয়াক্ত)').hasMatch(t)) return null;

    DateTime? at;
    final rel = _relRe.firstMatch(t);
    var rest = t;
    if (rel != null) {
      final v = double.parse(rel.group(1) ?? rel.group(4)!);
      final unit = rel.group(2) ?? rel.group(5)!;
      final mins = (RegExp(n(r'^(ঘ|h)')).hasMatch(unit) ? v * 60 : v).round();
      at = now.add(Duration(minutes: mins));
      rest = rest.replaceAll(rel.group(0)!, ' ');
    } else {
      final c = clock(t, bias: 'auto');
      if (c != null) {
        final off = _dayAfter.hasMatch(t) ? 2 : (_tomorrow.hasMatch(t) ? 1 : 0);
        var (h, m) = c;
        // সকাল/রাত বলা না থাকলে: আজকের সামনের প্রথম সময় (৮টা → এখন ৯টা হলে রাত ৮টা)
        final hasPeriod = re(_period).hasMatch(t) || re(r'(am|pm)').hasMatch(t);
        if (!hasPeriod && off == 0 && h < 12 && !DateTime(now.year, now.month, now.day, h, m).isAfter(now)) h += 12;
        at = nextAt(now, h, m, dayOffset: off);
        rest = rest.replaceAll(_clockRe, ' ');
      }
    }
    if (at == null) return BotCommand(BotCmd.reminderAdd, text: _reminderText(rest), raw: raw); // সময় জিজ্ঞেস করবে
    return BotCommand(BotCmd.reminderAdd, at: at, text: _reminderText(rest), raw: raw);
  }

  static String _reminderText(String s) {
    var t = s.replaceAll(_remindWord, ' ');
    t = t.replaceAll(re(_period), ' ').replaceAll(_tomorrow, ' ').replaceAll(_dayAfter, ' ');
    t = t.replaceAll(word(r'আমাকে|আমায়|me|to|আজ|আজকে|today|প্লিজ|please|যেন|যে|that|পরে|after|later|at|এ|তে'), ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[,:\- ]+|[,:\- ]+$'), '').trim();
    return t;
  }

  // ---------- ৩ ঘুম ----------
  static final _sleepWord = re(r'(ঘুমাব|ঘুমাবো|ঘুমাতে|ঘুমানোর|ঘুমাই|ঘুম|শুতে|শোব|শুবো|sleep|bed\s*time|bedtime)');
  static final _wakeWord = re(r'(উঠব|উঠবো|উঠতে|ওঠার|ওঠা|জাগব|জাগবো|wake|get up)');
  static final _alarmWord = re(r'(অ্যালার্ম|এলার্ম|এলার্ম|alarm)');
  static final _offWord = word(r'বন্ধ|অফ|off|disable|বাদ|বাতিল|cancel|লাগবে না|দরকার নেই');
  static final _onWord = word(r'চালু|অন|on|enable|খোলো|খুলে দাও');

  static BotCommand? _sleep(String raw, String t, DateTime now) {
    if (re(r'(কত\s*(ঘণ্টা)?\s*ঘুমি|ঘুমের\s*(হিসাব|ইতিহাস|রিপোর্ট)|sleep\s*(history|report)|how much.{0,10}sleep)').hasMatch(t)) {
      return BotCommand(BotCmd.sleepHistory, n: re(r'(মাস|month)').hasMatch(t) ? 30 : 7, raw: raw);
    }
    if (re(r'(ঘুম থেকে উঠলাম|ঘুম থেকে উঠেছি|উঠে গেছি|উঠলাম|i.?m awake|woke up|good morning|শুভ সকাল)').hasMatch(t)) {
      return BotCommand(BotCmd.sleepWake, raw: raw);
    }
    if (re(r'(ঘুমাতে যাচ্ছি|এখন ঘুমাব|এখন ঘুমাবো|ঘুমাচ্ছি|শুতে যাচ্ছি|going to sleep|going to bed|good night|শুভ রাত্রি)').hasMatch(t)) {
      return BotCommand(BotCmd.sleepNow, raw: raw);
    }

    final hasAlarm = _alarmWord.hasMatch(t);
    final hasSleep = _sleepWord.hasMatch(t);
    final hasWake = _wakeWord.hasMatch(t);
    final hasTimer = re(r'(টাইমার|timer)').hasMatch(t);

    // "২ মিনিটের জন্য এলার্ম সেট করো", "১০ মিনিট পরে অ্যালার্ম", "৩০ মিনিটের টাইমার" = এক বারের অ্যালার্ম
    if (hasAlarm || hasTimer) {
      final rel = re(r'(\d+(?:\.\d+)?)\s*(মিনিট|মিঃ|min|mins|minutes?|ঘণ্টা|ঘন্টা|hours?|hrs?|h|সেকেন্ড|sec|secs|seconds?)(?![a-z])').firstMatch(t);
      if (rel != null) {
        final v = double.parse(rel.group(1)!);
        final u = rel.group(2)!;
        final secs = RegExp(n(r'^(ঘ|h)')).hasMatch(u)
            ? v * 3600
            : RegExp(n(r'^(সে|sec)')).hasMatch(u)
                ? v
                : v * 60;
        return BotCommand(BotCmd.reminderAdd,
            at: now.add(Duration(seconds: secs.round().clamp(5, 24 * 3600))), text: hasTimer ? 'টাইমার শেষ' : 'অ্যালার্ম', value: 'alarm', raw: raw);
      }
    }

    if (hasAlarm) {
      // সকাল/ওঠার কথা না থাকলে ঘড়ির সময়ের অ্যালার্ম = এক বারের, সকালের ওঠার সময় বদলায় না
      final c0 = clock(t);
      final hasPeriodWord = re(_period).hasMatch(t) || re(r'(am|pm)').hasMatch(t);
      // "অ্যালার্ম ৫:৩০" — রাত/বিকাল বলা না থাকলে ভোর ৩টা–১০টার সময় = সকালের ওঠার অ্যালার্ম
      final earlyNoPeriod = c0 != null && !hasPeriodWord && c0.$1 >= 3 && c0.$1 <= 10;
      final morning = earlyNoPeriod || re(r'(সকাল|ভোর|ঘুম থেকে|ওঠা|উঠব|উঠতে|ওঠার|জাগ|wake|morning)').hasMatch(t);
      if (c0 != null && !morning && !_offWord.hasMatch(t)) {
        var (h, m) = c0;
        if (!hasPeriodWord && h < 12 && !DateTime(now.year, now.month, now.day, h, m).isAfter(now)) h += 12;
        final off = _dayAfter.hasMatch(t) ? 2 : (_tomorrow.hasMatch(t) ? 1 : 0);
        return BotCommand(BotCmd.reminderAdd, at: nextAt(now, h % 24, m, dayOffset: off), text: 'অ্যালার্ম', value: 'alarm', raw: raw);
      }
      // "গণিতের অ্যালার্ম বন্ধ" = টাস্কের অ্যালার্ম, ঘুমের না
      final subject = _clean(t, [_alarmWord, _offWord, _onWord, _tomorrow, word(r'আজ|আজকে|today|সকালের|সকাল|morning|ঘুমের|ওঠার|টাস্কের|task|করো|দাও|কর|set|এর|সেট'), _clockRe]);
      final c = clock(t);
      if (subject.isNotEmpty && c == null && RegExp('[ঀ-৿a-z]').hasMatch(subject)) {
        if (_offWord.hasMatch(t) || _onWord.hasMatch(t)) {
          return BotCommand(BotCmd.taskAlarm, subject: subject, flag: !_offWord.hasMatch(t), raw: raw);
        }
      }
      if (_offWord.hasMatch(t) && c == null) return BotCommand(BotCmd.alarmOff, raw: raw);
      if (c != null) return BotCommand(BotCmd.alarmSet, at: nextAt(now, c.$1, c.$2), raw: raw);
    }

    if (hasSleep || hasWake) {
      DateTime? bed, wake;
      for (final seg in t.split(re(r'[,;।]|\s(আর|এবং|and|then|তারপর)\s'))) {
        if (_sleepWord.hasMatch(seg) && !_wakeWord.hasMatch(seg)) {
          final c = clock(seg, bias: 'bed');
          if (c != null) bed = nextAt(now, c.$1, c.$2);
        } else if (_wakeWord.hasMatch(seg)) {
          final c = clock(seg);
          if (c != null) wake = nextAt(bed ?? now, c.$1, c.$2);
        }
      }
      if (bed != null || wake != null) {
        if (bed != null && wake != null && !wake.isAfter(bed)) wake = wake.add(const Duration(days: 1));
        return BotCommand(BotCmd.sleepSet, at: bed, at2: wake, raw: raw);
      }
    }
    return null;
  }

  // ---------- ৯ সেটিংস ----------
  static const themeWords = {
    'dark': ['ডার্ক', 'অন্ধকার', 'dark', 'রাতের থিম', 'কালো'],
    'light': ['লাইট', 'আলো', 'light', 'সাদা', 'দিনের থিম'],
    'aurora': ['aurora', 'অরোরা', 'সবুজ'],
    'ocean': ['ocean', 'ওশান', 'নীল', 'blue'],
    'sunset': ['sunset', 'সানসেট', 'সূর্যাস্ত'],
    'cyberpunk': ['cyberpunk', 'সাইবারপাঙ্ক', 'হলুদ'],
    'sakura': ['sakura', 'সাকুরা', 'গোলাপি', 'pink'],
    'nebula': ['nebula', 'নেবুলা', 'বেগুনি', 'purple'],
  };

  static BotCommand? _settings(String raw, String t) {
    // ভাষা
    if (re(r'(ভাষা|language|lang)').hasMatch(t) || re(r'(বাংলায় কথা|ইংরেজিতে কথা|speak english|in english|in bangla|switch to)').hasMatch(t)) {
      if (re(r'(ইংরেজি|ইংলিশ|english)').hasMatch(t)) return BotCommand(BotCmd.setLanguage, value: 'en', raw: raw);
      if (re(r'(বাংলা|bangla|bengali)').hasMatch(t)) return BotCommand(BotCmd.setLanguage, value: 'bn', raw: raw);
    }
    // থিম
    if (re(r'(থিম|theme|মোড|mode)').hasMatch(t) && !re(r'(ফোকাস|focus|পোমোডোরো)').hasMatch(t)) {
      for (final e in themeWords.entries) {
        if (e.value.any((w) => t.contains(n(w)))) return BotCommand(BotCmd.setTheme, value: e.key, raw: raw);
      }
    }
    // লেখার আকার
    if (re(r'(লেখা|লেখার|ফন্ট|অক্ষর|টেক্সট|text|font)').hasMatch(t) && re(r'(বড়|ছোট|স্বাভাবিক|আগের মতো|bigger|larger|smaller|normal|reset|size|সাইজ|বিগার|বিজ্ঞের|স্মলার)').hasMatch(t)) {
      final v = re(r'(স্বাভাবিক|আগের মতো|normal|reset)').hasMatch(t)
          ? 'normal'
          : re(r'(ছোট|smaller|স্মলার)').hasMatch(t)
              ? 'smaller'
              : 'bigger';
      return BotCommand(BotCmd.textSize, value: v, raw: raw);
    }
    // রাতের সারাংশ
    if (re(r'(রাতের সারাংশ|সারাংশ|nightly summary|night summary|summary)').hasMatch(t)) {
      final c = clock(t, bias: 'pm');
      if (c != null) return BotCommand(BotCmd.nightlySummary, at: DateTime(2000, 1, 1, c.$1, c.$2), flag: true, raw: raw);
      if (_offWord.hasMatch(t)) return BotCommand(BotCmd.nightlySummary, flag: false, raw: raw);
      if (_onWord.hasMatch(t)) return BotCommand(BotCmd.nightlySummary, flag: true, raw: raw);
    }
    // শুরুর ফোকাস স্ক্রিন
    if (re(r'(ফোকাস স্ক্রিন|ফোকাস মোড স্ক্রিন|শুরুর স্ক্রিন|focus screen|start screen)').hasMatch(t)) {
      final v = _offWord.hasMatch(t) ? 'off' : (re(r'(বাটন|manual|নিজে)').hasMatch(t) ? 'manual' : 'auto');
      return BotCommand(BotCmd.focusScreen, value: v, raw: raw);
    }
    // শব্দ / ভাইব্রেশন
    if (re(r'(ভাইব্রেশন|ভাইব্রেট|কাঁপা|vibration|vibrate)').hasMatch(t) && (_offWord.hasMatch(t) || _onWord.hasMatch(t))) {
      return BotCommand(BotCmd.vibration, flag: !_offWord.hasMatch(t), raw: raw);
    }
    if (re(r'(শব্দ|সাউন্ড|আওয়াজ|sound)').hasMatch(t) && (_offWord.hasMatch(t) || _onWord.hasMatch(t)) && !re(r'(বৃষ্টি|rain|গান|music)').hasMatch(t)) {
      return BotCommand(BotCmd.sound, flag: !_offWord.hasMatch(t), raw: raw);
    }
    return null;
  }

  // ---------- ১০ নামাজ, অভিধান, খবর ----------
  static const prayerNames = {
    'Fajr': ['ফজর', 'fajr'],
    'Dhuhr': ['যোহর', 'জোহর', 'যুহর', 'জুমা', 'zuhr', 'dhuhr', 'zohr', 'jumma'],
    'Asr': ['আসর', 'asr'],
    'Maghrib': ['মাগরিব', 'maghrib'],
    'Isha': ['এশা', 'ইশা', 'এশার', 'isha'],
  };
  static String? prayerIn(String t) {
    for (final e in prayerNames.entries) {
      if (e.value.any((w) => t.contains(n(w)))) return e.key;
    }
    return null;
  }

  static BotCommand? _info(String raw, String t) {
    final prayer = prayerIn(t);
    final isPrayerTalk = prayer != null || re(r'(নামাজ|নামায|সালাত|prayer|namaz|ওয়াক্ত)').hasMatch(t);
    if (isPrayerTalk && _remindWord.hasMatch(t)) {
      final m = re(r'(\d+)\s*(মিনিট|min)').firstMatch(t);
      return BotCommand(BotCmd.prayerReminder, subject: prayer ?? '', n: m == null ? 0 : int.parse(m.group(1)!), raw: raw);
    }
    if (isPrayerTalk && re(r'(কখন|কয়টায়|কটায়|সময়|পরের|next|when|time|বাকি)').hasMatch(t)) {
      return BotCommand(BotCmd.nextPrayer, subject: prayer ?? '', raw: raw);
    }

    // অভিধান: "diligent মানে কী", "meaning of diligent", "persistent অর্থ"
    final mean1 = RegExp(r'^(?:what is the )?meaning of ([a-z][a-z\- ]{1,30})$').firstMatch(t);
    final mean2 = re(r'^([a-z][a-z\-]{1,30}(?: [a-z\-]{1,20})?)\s*(?:শব্দের|এর|word)?\s*(?:মানে|অর্থ|meaning|mane|ortho)').firstMatch(t);
    final w = mean1?.group(1) ?? mean2?.group(1);
    if (w != null) return BotCommand(BotCmd.dictionary, subject: w.trim(), raw: raw);

    if (re(r'(আজকের খবর|খবর দেখাও|খবর কী|খবর কি|শিরোনাম|headlines?|news|সংবাদ)').hasMatch(t) && t.split(' ').length <= 5) {
      return BotCommand(BotCmd.news, raw: raw);
    }
    return null;
  }

  // ---------- ১২ সোশ্যাল ----------
  static BotCommand? _social(String raw, String t) {
    if (re(r'(কত নম্বরে|কত নাম্বারে|আমার (র‍্যাংক|র্যাংক|পজিশন|অবস্থান)|my rank|leaderboard|লিডারবোর্ড)').hasMatch(t)) {
      return BotCommand(BotCmd.myRank, value: re(r'(সপ্তাহ|week)').hasMatch(t) ? 'week' : 'all', raw: raw);
    }
    if (re(r'(নতুন মেসেজ|মেসেজ আছে|unread|new messages?|কে মেসেজ|কেউ মেসেজ)').hasMatch(t)) return BotCommand(BotCmd.unread, raw: raw);
    if (re(r'(ফ্রেন্ড রিকোয়েস্ট|বন্ধুত্বের অনুরোধ|friend requests?)').hasMatch(t)) return BotCommand(BotCmd.friendRequests, raw: raw);
    if (re(r'(স্টাডি রুম|study room)').hasMatch(t)) return BotCommand(BotCmd.openStudyRoom, raw: raw);

    final forum = re(r'^(ফোরামে|forum)\s*(প্রশ্ন|পোস্ট|post|ask)?\s*(করো|করুন|দাও)?\s*[:\-]\s*(.+)$').firstMatch(t);
    if (forum != null) {
      final text = raw.substring(raw.indexOf(RegExp(r'[:\-]')) + 1).trim();
      return BotCommand(BotCmd.forumAsk, text: text, raw: raw);
    }

    // "রাকিবকে লিখো: কাল পড়তে বসবি?" / "message rakib: ..."
    final m1 = re(r'^(.{1,30}?)(?:কে|রে|ের কাছে|এর কাছে)\s*(?:মেসেজ\s*(?:দাও|পাঠাও|করো)|লিখো|লিখে দাও|বলো|বলে দাও|জানাও|জানিয়ে দাও)\s*[:\-–]?\s*(.+)$').firstMatch(t);
    final m2 = RegExp(r'^(?:message|msg|text|tell)\s+([^:]{1,30}?)\s*[:\-–]\s*(.+)$').firstMatch(t);
    final m = m1 ?? m2;
    if (m != null) {
      // আসল লেখার বড়-ছোট অক্ষর রাখতে মূল লেখা থেকে কেটে নেওয়া
      final msgLower = m.group(2)!;
      final at = raw.toLowerCase().lastIndexOf(msgLower.length > 4 ? msgLower.substring(0, 4) : msgLower);
      final msg = at >= 0 ? raw.substring(at).trim() : msgLower;
      return BotCommand(BotCmd.sendMessage, subject: m.group(1)!.trim(), text: msg, raw: raw);
    }
    return null;
  }

  // ---------- ৮ শিট ----------
  static final _sheetW = re(r'(শিট|শীট|sheet)');
  static BotCommand? _sheet(String raw, String t) {
    if (!_sheetW.hasMatch(t)) return null;
    if (re(r'(শুধু লগ|only log|log only)').hasMatch(t)) return BotCommand(BotCmd.sheetMode, value: 'log', raw: raw);
    if (re(r'(শিট|শীট|sheet)\s*(বট|সংযোগ|connection)?\s*(বন্ধ|অফ|off|disable|লাগবে না|চাই না)').hasMatch(t)) {
      return BotCommand(BotCmd.sheetMode, value: 'off', raw: raw);
    }
    if (re(r'(শিট|শীট|sheet)\s*(বট|সংযোগ)?\s*(চালু|অন|on|enable)').hasMatch(t)) return BotCommand(BotCmd.sheetMode, value: 'full', raw: raw);
    final open = re(r'(খোলো|খুলুন|খোল|দেখাও|দেখি|open|show)').hasMatch(t);
    if (open && !re(r'(রুটিন|routine|লগ|log)').hasMatch(t)) {
      final name = _clean(t, [_sheetW, re(r'(খোলো|খুলুন|খোল|দেখাও|দেখি|open|show|আমার|my|টা|টি|the)')]);
      return BotCommand(BotCmd.openSheet, subject: name, raw: raw);
    }
    return null;
  }

  // ---------- ১ রুটিন ----------
  static BotCommand? _routine(String raw, String t, DateTime now) {
    // গত সপ্তাহ/গতকাল কী বাকি
    if (re(r'(গত সপ্তাহ|গতকাল|last week|yesterday|এই সপ্তাহ|this week).{0,20}(বাকি|হয়নি|মিস|missed|pending|left|কী কী|কি কি)').hasMatch(t)) {
      final days = re(r'(গতকাল|yesterday)').hasMatch(t) ? 1 : 7;
      return BotCommand(BotCmd.pastSummary, n: days, value: re(r'(এই সপ্তাহ|this week)').hasMatch(t) ? 'this' : 'last', raw: raw);
    }

    // টপিক/নোট: "গণিতের টপিক: সূচক", "ইংরেজির নোট: Tense ভালো করে"
    final topic = re(r'^(.{1,30}?)(?:এর|ের|র)?\s*(টপিক|topic|নোট|note|notes)\s*[:\-–]\s*(.+)$').firstMatch(t);
    if (topic != null) {
      final isNote = re(r'(নোট|note)').hasMatch(topic.group(2)!);
      final cut = raw.indexOf(RegExp(r'[:\-–]'));
      return BotCommand(BotCmd.taskTopic,
          subject: _clean(topic.group(1)!, []), text: cut >= 0 ? raw.substring(cut + 1).trim() : topic.group(3)!, value: isNote ? 'note' : 'topic', raw: raw);
    }

    // সাপ্তাহিক রুটিন
    final wd = weekdaysIn(t);
    final weeklyTalk = re(r'(প্রতি|প্রত্যেক|every|সাপ্তাহিক|weekly|রোজ|প্রতিদিন|daily)').hasMatch(t);
    if (wd.isNotEmpty && (weeklyTalk || re(r'(সাপ্তাহিক রুটিন|weekly routine)').hasMatch(t))) {
      final del = re(r'(বাদ|মুছ|ডিলিট|delete|remove|সরাও)').hasMatch(t);
      final dayWords = _weekdayWords.keys.toList();
      if (del) {
        final s = _clean(t, [...dayWords, re(r'(প্রতি|প্রত্যেক|every|সাপ্তাহিক|weekly|রুটিন|routine|থেকে|from|বাদ|দাও|দিন|মুছে|মুছো|ফেলো|ডিলিট|delete|remove|সরাও|রোজ|প্রতিদিন|daily)')]);
        if (s.isNotEmpty) return BotCommand(BotCmd.weeklyRemove, subject: s, weekdays: wd, raw: raw);
      } else {
        var cleaned = t;
        for (final r in [...dayWords, re(r'(প্রতি|প্রত্যেক|every|সাপ্তাহিক|weekly|রুটিনে|রুটিন|routine|রোজ|প্রতিদিন|daily|যোগ করো|যোগ|add)')]) {
          cleaned = cleaned.replaceAll(r, ' ');
        }
        final p = QuickTaskParser.parse(cleaned, now: DateTime(now.year, now.month, now.day, 0, 1));
        if (p.subject.trim().isNotEmpty && p.timeFound) {
          return BotCommand(BotCmd.weeklyAdd, subject: p.subject.trim(), at: p.start, at2: p.end, weekdays: wd, raw: raw);
        }
      }
    }

    // টাস্ক শুরু: "গণিত শুরু করছি", "start math"
    final start = re(r'^(.{1,30}?)\s*(?:পড়া\s*)?(শুরু করছি|শুরু করলাম|শুরু করো|শুরু করি|শুরু)$').firstMatch(t) ?? RegExp(r'^(?:start|begin)\s+(.{1,30})$').firstMatch(t);
    if (start != null) {
      final s = _clean(start.group(1)!, [word('এখন|now|আজকের|today|টাস্ক|task')]);
      if (s.isNotEmpty && !re(r'(পোমোডোরো|pomodoro|স্টপওয়াচ|stopwatch|টাইমার|timer)').hasMatch(s)) {
        return BotCommand(BotCmd.taskStart, subject: s, raw: raw);
      }
    }
    return null;
  }
}
