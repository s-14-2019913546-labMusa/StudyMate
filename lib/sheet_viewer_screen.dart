import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'google_sheet_routine_service.dart';
import 'language_manager.dart';
import 'sheets_edit_service.dart';

/// Google Sheet অ্যাপের ভেতরেই দেখায় ও বদলায়:
///  • সহজ টেবিল — খোঁজা, সারি পড়া/কপি, ফোনে রাখা কপি (অফলাইন)। Google অ্যাকাউন্ট
///    সংযোগ করা থাকলে সারিতে চেপে এডিট, নতুন সারি যোগ, সারি মোছা।
///  • শিটের মতো — Google Sheets-এ যেমন আছে হুবহু (রং, মার্জ করা ঘর), ইন্টারনেট লাগে।
/// নিচের ট্যাব দিয়ে শিটের এক পাতা থেকে আরেক পাতায় যাওয়া যায়।
class SheetViewerScreen extends StatefulWidget {
  final String url;
  final String title;
  const SheetViewerScreen({super.key, required this.url, required this.title});

  @override
  State<SheetViewerScreen> createState() => _SheetViewerScreenState();
}

/// শিটের একটা পাতা (ট্যাব)। [title] শিটে যেমন লেখা, [name] দেখানোর জন্য।
class SheetTab {
  final String name;
  final String gid;
  final String title;
  const SheetTab(this.name, this.gid, {String? title}) : title = title ?? name;
}

String? sheetIdFromUrl(String url) => RegExp(r'/spreadsheets/d/([a-zA-Z0-9-_]+)').firstMatch(url)?.group(1);

String? gidFromUrl(String url) => RegExp(r'[#&?]gid=([0-9]+)').firstMatch(url)?.group(1);

/// শিটের htmlview পাতা থেকে সব ট্যাবের নাম আর gid বের করে।
List<SheetTab> parseSheetTabs(String html) {
  final re = RegExp(r'\{name: "((?:[^"\\]|\\.)*)", pageUrl: "(?:[^"\\]|\\.)*", gid: "([0-9]+)"');
  final seen = <String>{};
  final tabs = <SheetTab>[];
  for (final m in re.allMatches(html)) {
    final gid = m.group(2)!;
    if (!seen.add(gid)) continue;
    final raw = _unescapeJs(m.group(1)!);
    tabs.add(SheetTab(raw.replaceAll('_', ' '), gid, title: raw));
  }
  return tabs;
}

String _unescapeJs(String s) => s.replaceAllMapped(
      RegExp(r'\\(x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|.)'),
      (m) {
        final e = m.group(1)!;
        if (e.startsWith('x') && e.length == 3) return String.fromCharCode(int.parse(e.substring(1), radix: 16));
        if (e.startsWith('u') && e.length == 5) return String.fromCharCode(int.parse(e.substring(1), radix: 16));
        return e;
      },
    );

/// CSV লেখাকে সারি/ঘরে ভাগ করে (সব সারি, খালিগুলোও)। কোটেশনের ভেতরের কমা ও নতুন লাইন ঠিক রাখে।
List<List<String>> parseCsvRaw(String csv) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < csv.length; i++) {
    final ch = csv[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < csv.length && csv[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < csv.length && csv[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// খালি সারি আর ডানদিকের খালি কলাম বাদ দেয়; প্রতিটা সারির শিটের আসল নম্বর (1 থেকে) রাখে।
({List<List<String>> rows, List<int> rowNums}) compactRows(List<List<String>> raw) {
  final rows = <List<String>>[];
  final nums = <int>[];
  var width = 0;
  for (var i = 0; i < raw.length; i++) {
    final r = raw[i];
    if (!r.any((c) => c.trim().isNotEmpty)) continue;
    for (var c = r.length - 1; c >= 0; c--) {
      if (r[c].trim().isNotEmpty) {
        if (c + 1 > width) width = c + 1;
        break;
      }
    }
    rows.add(r);
    nums.add(i + 1);
  }
  return (
    rows: [
      for (final r in rows) [for (var c = 0; c < width; c++) c < r.length ? r[c].trim() : ''],
    ],
    rowNums: nums,
  );
}

/// পুরনো নাম, টেস্টে ব্যবহার হয়: CSV → খালি বাদ দেওয়া সারি।
List<List<String>> parseCsvTable(String csv) => compactRows(parseCsvRaw(csv)).rows;

class _SheetViewerScreenState extends State<SheetViewerScreen> {
  static const _modePrefKey = 'sheet_view_mode_v1'; // 'table' বা 'sheet'

  late final String? _sheetId = sheetIdFromUrl(widget.url);
  List<SheetTab> _tabs = const [];
  bool _apiTabs = false; // ট্যাবের নাম API থেকে আনা হয়েছে (আসল নাম)
  String? _gid; // এখন কোন পাতা খোলা
  bool _asSheet = false; // true = Google Sheets-এর মতো

  List<List<String>>? _rows;
  List<int> _rowNums = const [];
  DateTime? _savedAt; // কখনকার কপি দেখাচ্ছি
  bool _offline = false;
  bool _loading = true;
  String? _error;
  String _q = '';
  final _search = TextEditingController();
  final _hScroll = ScrollController();

  bool _connected = false; // Google অ্যাকাউন্টে সংযোগ → এডিট করা যায়
  bool _readOnly = false; // সংযোগ আছে কিন্তু এই শিটে এডিটের অনুমতি নেই

  WebViewController? _web;
  int _webProgress = 0;

  @override
  void initState() {
    super.initState();
    _gid = gidFromUrl(widget.url);
    _start();
  }

  @override
  void dispose() {
    _search.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  // ───────── ফোনে রাখা কপি ─────────
  String get _cacheKey =>
      'sheet_view_rows_${base64Url.encode(utf8.encode('${_sheetId ?? widget.url.trim()}|${_gid ?? ''}'))}';
  String get _tabsKey => 'sheet_view_tabs_${_sheetId ?? widget.url.trim()}';

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _asSheet = prefs.getString(_modePrefKey) == 'sheet';
      final cachedTabs = prefs.getString(_tabsKey);
      if (cachedTabs != null) {
        _tabs = [
          for (final t in jsonDecode(cachedTabs) as List)
            SheetTab(t['n'] as String, t['g'] as String, title: t['t'] as String?),
        ];
      }
    } catch (e) {
      debugPrint('Sheet viewer prefs failed: $e');
    }
    _gid ??= _tabs.isNotEmpty ? _tabs.first.gid : null;
    _connected = await SheetsEditService.connectSilently();
    if (mounted) setState(() {});
    if (!_connected) _loadTabsFromWeb();
    if (_asSheet) {
      _openWeb();
    } else {
      _loadTable();
    }
  }

  Future<void> _saveTabs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tabsKey, jsonEncode([for (final t in _tabs) {'n': t.name, 'g': t.gid, 't': t.title}]));
    } catch (_) {}
  }

  Future<void> _loadTabsFromWeb() async {
    if (_sheetId == null) return;
    try {
      final res = await http
          .get(Uri.parse('https://docs.google.com/spreadsheets/d/$_sheetId/htmlview'))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final tabs = parseSheetTabs(utf8.decode(res.bodyBytes));
      if (tabs.isEmpty || !mounted || _apiTabs) return;
      setState(() {
        _tabs = tabs;
        _gid ??= tabs.first.gid;
      });
      _saveTabs();
    } catch (e) {
      debugPrint('Sheet tabs failed: $e');
    }
  }

  Future<void> _loadTabsFromApi() async {
    final list = await SheetsEditService.tabs(_sheetId!);
    _tabs = [for (final t in list) SheetTab(t.title.replaceAll('_', ' '), t.gid, title: t.title)];
    _apiTabs = true;
    if (_gid == null || !_tabs.any((t) => t.gid == _gid)) {
      _gid = _tabs.isNotEmpty ? _tabs.first.gid : null;
    }
    _saveTabs();
  }

  SheetTab? get _currentTab {
    for (final t in _tabs) {
      if (t.gid == _gid) return t;
    }
    return null;
  }

  String get _csvSource => _sheetId == null
      ? widget.url
      : 'https://docs.google.com/spreadsheets/d/$_sheetId/export?format=csv${_gid == null ? '' : '&gid=$_gid'}';

  String get _webUrl => _sheetId == null
      ? widget.url
      : 'https://docs.google.com/spreadsheets/d/$_sheetId/htmlview/sheet?headers=true${_gid == null ? '' : '&gid=$_gid'}';

  Future<void> _loadTable() async {
    final gidAtStart = _gid;
    setState(() {
      _loading = true;
      _error = null;
    });
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (cached != null && _rows == null) {
        final m = jsonDecode(cached) as Map<String, dynamic>;
        final c = compactRows([for (final r in m['rows'] as List) List<String>.from(r as List)]);
        setState(() {
          _rows = c.rows;
          _rowNums = c.rowNums;
          _savedAt = DateTime.tryParse(m['at'] as String? ?? '');
          _offline = true;
        });
      }
    } catch (e) {
      debugPrint('Sheet cache read failed: $e');
    }

    List<List<String>>? raw;
    Object? failure;

    // ১) Google অ্যাকাউন্ট সংযুক্ত থাকলে সরাসরি API থেকে (তাজা, private শিটও চলে)
    if (_connected && _sheetId != null) {
      try {
        if (!_apiTabs) await _loadTabsFromApi();
        final tab = _currentTab;
        if (tab != null) {
          raw = await SheetsEditService.values(_sheetId, tab.title);
          _readOnly = false;
        }
      } on SheetsEditException catch (e) {
        debugPrint('Sheets API read failed: $e');
        if (e.kind == SheetsEditError.notConnected) _connected = false;
        if (e.kind == SheetsEditError.noPermission) _readOnly = true;
        if (!_apiTabs) _loadTabsFromWeb(); // API-তে না পেলে লিংক থেকে পাতার নাম
        failure = e;
      } catch (e) {
        debugPrint('Sheets API read failed: $e');
        failure = e;
      }
    }

    // ২) না হলে লিংক থেকে (Anyone with the link)
    if (raw == null) {
      try {
        raw = parseCsvRaw(await GoogleSheetRoutineService.fetchCsvContent(_csvSource));
        failure = null;
      } catch (e) {
        failure ??= e;
      }
    }

    if (!mounted || gidAtStart != _gid) return; // এর মধ্যে অন্য পাতায় গেলে বাদ
    if (raw != null) {
      final now = DateTime.now();
      final c = compactRows(raw);
      setState(() {
        _rows = c.rows;
        _rowNums = c.rowNums;
        _savedAt = now;
        _offline = false;
        _loading = false;
      });
      try {
        await prefs?.setString(_cacheKey, jsonEncode({'rows': raw, 'at': now.toIso8601String()}));
      } catch (e) {
        debugPrint('Sheet cache write failed: $e');
      }
    } else {
      setState(() {
        _loading = false;
        _error = _errorText(failure);
      });
    }
  }

  String _errorText(Object? e) {
    if (e is SheetsEditException) {
      switch (e.kind) {
        case SheetsEditError.noPermission:
          return trx('This Google account cannot edit this sheet. Ask the owner to share it with you as Editor.',
              'এই Google অ্যাকাউন্টে শিটটা এডিট করার অনুমতি নেই। শিটের মালিককে বলুন আপনাকে Editor হিসেবে শেয়ার করতে।');
        case SheetsEditError.notConnected:
          return trx('Google account is not connected.', 'Google অ্যাকাউন্ট সংযুক্ত নেই।');
        case SheetsEditError.notFound:
          return trx('Sheet not found. Check the link.', 'শিট পাওয়া যায়নি। লিংকটা দেখুন।');
        case SheetsEditError.other:
          return trx('Google Sheets error: ${e.detail ?? ''}', 'Google Sheets-এ সমস্যা: ${e.detail ?? ''}');
      }
    }
    return (e?.toString() ?? '').replaceFirst('Exception: ', '');
  }

  void _openWeb() {
    final c = _web ??= WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..enableZoom(true)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) {
          if (mounted) setState(() => _webProgress = p);
        },
        onNavigationRequest: (req) {
          // শিটের ভেতরের লিংক (অন্য সাইট) বাইরের ব্রাউজারে খোলে
          if (req.url.contains('docs.google.com/spreadsheets') || req.url.startsWith('about:')) {
            return NavigationDecision.navigate;
          }
          launchUrl(Uri.parse(req.url), mode: LaunchMode.externalApplication);
          return NavigationDecision.prevent;
        },
      ));
    _webProgress = 0;
    c.loadRequest(Uri.parse(_webUrl));
    if (mounted) setState(() {});
  }

  Future<void> _setMode(bool asSheet) async {
    if (asSheet == _asSheet) return;
    setState(() => _asSheet = asSheet);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modePrefKey, asSheet ? 'sheet' : 'table');
    } catch (_) {}
    if (asSheet) {
      _openWeb();
    } else {
      _loadTable(); // শিটের মতো ভিউতে থাকার সময় কিছু বদলালে নতুনটা আনে
    }
  }

  void _selectTab(String gid) {
    if (gid == _gid) return;
    setState(() {
      _gid = gid;
      _rows = null;
      _rowNums = const [];
      _savedAt = null;
      _offline = false;
      _error = null;
      _q = '';
      _search.clear();
    });
    if (_asSheet) {
      _openWeb();
    } else {
      _loadTable();
    }
  }

  void _reload() {
    if (_asSheet) {
      _openWeb();
    } else {
      _loadTable();
    }
    if (!_connected) _loadTabsFromWeb();
  }

  Future<void> _connect() async {
    try {
      final ok = await SheetsEditService.connect();
      if (!ok) return;
      setState(() {
        _connected = true;
        _apiTabs = false;
        _readOnly = false;
      });
      _snack(trx('Connected ✓ Tap a row to edit it.', 'সংযুক্ত হয়েছে ✓ এডিট করতে সারিতে চাপুন।'));
      _loadTable();
    } catch (e) {
      debugPrint('Sheets connect failed: $e');
      _snack(trx('Could not connect to Google.', 'Google-এ সংযোগ হয়নি।'));
    }
  }

  Future<void> _switchAccount() async {
    await SheetsEditService.signOut();
    setState(() => _connected = false);
    await _connect();
  }

  Future<void> _openInSheetsApp() async {
    final link = _sheetId == null
        ? widget.url
        : 'https://docs.google.com/spreadsheets/d/$_sheetId/edit${_gid == null ? '' : '#gid=$_gid'}';
    final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    if (!ok) _snack(trx('Could not open Google Sheets.', 'Google Sheets খোলা যায়নি।'));
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  bool get _canEdit => _connected && !_readOnly && _sheetId != null && _currentTab != null && _rows != null;

  // ───────── এডিট ─────────
  /// কলামের নাম: প্রথম সারির লেখা, না থাকলে কলামের অক্ষর (A, B …)
  String _colLabel(int c) {
    final rows = _rows;
    final h = (rows != null && rows.isNotEmpty && c < rows.first.length) ? rows.first[c] : '';
    final letter = SheetsEditService.columnLetter(c);
    return h.isEmpty ? letter : '$h ($letter)';
  }

  Future<void> _editRow(int index) async {
    final rows = _rows!;
    final original = rows[index];
    final rowNumber = _rowNums[index];
    final result = await showModalBottomSheet<_RowEditResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RowEditor(
        title: trx('Edit row $rowNumber', 'সারি ${LanguageManager.toBnDigits('$rowNumber')} এডিট'),
        labels: [for (var c = 0; c < original.length; c++) _colLabel(c)],
        initial: original,
        allowDelete: true,
      ),
    );
    if (result == null || !mounted) return;
    final tab = _currentTab!;

    if (result.delete) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(trx('Delete row $rowNumber from the sheet?', 'শিট থেকে সারি ${LanguageManager.toBnDigits('$rowNumber')} মুছবেন?')),
          content: Text(trx('This removes it from Google Sheets too.', 'এটা Google Sheet থেকেও মুছে যাবে।')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(trx('Cancel', 'বাতিল'))),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(trx('Delete', 'মুছুন'), style: const TextStyle(color: Colors.red))),
          ],
        ),
      );
      if (sure != true) return;
      await _write(() async {
        await SheetsEditService.deleteRow(_sheetId!, tab.gid, rowNumber);
        setState(() {
          final i = _rows!.indexOf(original);
          if (i >= 0) {
            _rows!.removeAt(i);
            _rowNums = [
              for (var k = 0; k < _rowNums.length; k++)
                if (k != i) (_rowNums[k] > rowNumber ? _rowNums[k] - 1 : _rowNums[k]),
            ];
          }
        });
      }, trx('Row deleted ✓', 'সারি মুছে ফেলা হয়েছে ✓'));
      return;
    }

    final changed = <int, String>{};
    for (var c = 0; c < original.length; c++) {
      if (result.values[c] != original[c]) changed[c] = result.values[c];
    }
    if (changed.isEmpty) return;
    await _write(() async {
      await SheetsEditService.updateCells(_sheetId!, tab.title, rowNumber, changed);
      setState(() {
        final i = _rows!.indexOf(original);
        if (i >= 0) {
          _rows![i] = [for (var c = 0; c < original.length; c++) changed[c] ?? original[c]];
        }
      });
    }, trx('Saved to Google Sheets ✓', 'Google Sheet-এ সেভ হয়েছে ✓'));
  }

  Future<void> _addRow() async {
    final rows = _rows!;
    final width = rows.isEmpty ? 3 : rows.first.length;
    final result = await showModalBottomSheet<_RowEditResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RowEditor(
        title: trx('New row', 'নতুন সারি'),
        labels: [for (var c = 0; c < width; c++) _colLabel(c)],
        initial: List.filled(width, ''),
        allowDelete: false,
      ),
    );
    if (result == null || !mounted || result.values.every((v) => v.trim().isEmpty)) return;
    final tab = _currentTab!;
    await _write(() async {
      final n = await SheetsEditService.appendRow(_sheetId!, tab.title, result.values);
      setState(() {
        _rows!.add(List.of(result.values));
        _rowNums = [..._rowNums, n ?? ((_rowNums.isEmpty ? 0 : _rowNums.last) + 1)];
      });
    }, trx('Row added to Google Sheets ✓', 'Google Sheet-এ নতুন সারি যোগ হয়েছে ✓'));
  }

  /// লেখার কাজ চালায়; ভুল হলে বুঝিয়ে বলে। শেষে ফোনে রাখা কপি মুছে দেয় যাতে পুরনো না দেখায়।
  Future<void> _write(Future<void> Function() body, String okText) async {
    setState(() => _loading = true);
    try {
      await body();
      _snack(okText);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_cacheKey);
      } catch (_) {}
    } on SheetsEditException catch (e) {
      if (e.kind == SheetsEditError.noPermission) setState(() => _readOnly = true);
      if (e.kind == SheetsEditError.notConnected) setState(() => _connected = false);
      _snack(_errorText(e));
    } catch (e) {
      debugPrint('Sheet write failed: $e');
      _snack(trx('Could not save. Check the internet and try again.', 'সেভ হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ───────── টেবিল ─────────
  List<int> get _visibleRowIndexes {
    final rows = _rows ?? const <List<String>>[];
    if (_q.isEmpty) return List.generate(rows.length, (i) => i);
    final q = _q.toLowerCase();
    return [
      for (var i = 0; i < rows.length; i++)
        if (i == 0 || rows[i].any((c) => c.toLowerCase().contains(q))) i,
    ];
  }

  List<double> _columnWidths(List<List<String>> rows) {
    if (rows.isEmpty) return const [];
    final cols = rows.first.length;
    final widths = List<double>.filled(cols, 70);
    for (final r in rows.take(300)) {
      for (var c = 0; c < cols && c < r.length; c++) {
        final longestLine = r[c].split('\n').fold<int>(0, (m, l) => l.length > m ? l.length : m);
        final w = (longestLine * 8.0 + 20).clamp(70.0, 240.0);
        if (w > widths[c]) widths[c] = w;
      }
    }
    return widths;
  }

  void _onRowTap(int index) {
    if (_canEdit) {
      _editRow(index);
    } else {
      _showRow(index);
    }
  }

  void _showRow(int index) {
    final rows = _rows!;
    final header = rows.first;
    final row = rows[index];
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(trx('Row ${index + 1}', 'সারি ${LanguageManager.toBnDigits('${index + 1}')}'),
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                ),
                TextButton.icon(
                  onPressed: () {
                    final text = [
                      for (var c = 0; c < row.length; c++)
                        if (row[c].isNotEmpty) index == 0 ? row[c] : '${header[c].isEmpty ? '-' : header[c]}: ${row[c]}',
                    ].join('\n');
                    Clipboard.setData(ClipboardData(text: text));
                    Navigator.pop(ctx);
                    _snack(trx('Copied ✓', 'কপি হয়েছে ✓'));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(trx('Copy', 'কপি')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var c = 0; c < row.length; c++)
              if (row[c].isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (index != 0 && header[c].isNotEmpty)
                        Text(header[c],
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.primary)),
                      SelectableText(row[c], style: const TextStyle(fontSize: 16, height: 1.4)),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  // ───────── স্ক্রিন ─────────
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = _rows;
    final busy = _asSheet ? _webProgress < 100 : _loading;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: trx('Reload', 'আবার আনুন'),
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'app') _openInSheetsApp();
              if (v == 'connect') _connect();
              if (v == 'switch') _switchAccount();
            },
            itemBuilder: (_) => [
              if (!_connected)
                PopupMenuItem(
                  value: 'connect',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.edit_note_rounded),
                    title: Text(trx('Connect Google account to edit', 'এডিটের জন্য Google অ্যাকাউন্ট সংযোগ')),
                  ),
                )
              else
                PopupMenuItem(
                  value: 'switch',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.switch_account_rounded),
                    title: Text(trx('Use another Google account', 'অন্য Google অ্যাকাউন্ট')),
                    subtitle: Text(SheetsEditService.email ?? ''),
                  ),
                ),
              PopupMenuItem(
                value: 'app',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.open_in_new_rounded),
                  title: Text(trx('Open in Google Sheets app', 'Google Sheets অ্যাপে খুলুন')),
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: (!_asSheet && _canEdit)
          ? FloatingActionButton.extended(
              onPressed: _loading ? null : _addRow,
              icon: const Icon(Icons.add_rounded),
              label: Text(trx('New row', 'নতুন সারি')),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, icon: const Icon(Icons.grid_on_rounded), label: Text(trx('As in Sheets', 'শিটের মতো'))),
                  ButtonSegment(
                      value: false,
                      icon: Icon(_connected ? Icons.edit_rounded : Icons.table_rows_rounded),
                      label: Text(_connected ? trx('Table · edit', 'টেবিল · এডিট') : trx('Simple table', 'সহজ টেবিল'))),
                ],
                selected: {_asSheet},
                onSelectionChanged: (s) => _setMode(s.first),
              ),
            ),
          ),
          if (busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
          if (!_connected) _connectBanner(scheme),
          if (_asSheet && _connected)
            _infoBar(scheme, trx('To edit, switch to "Table · edit" and tap a row.', 'এডিট করতে "টেবিল · এডিট"-এ গিয়ে সারিতে চাপুন।')),
          if (!_asSheet && _connected && _readOnly)
            _infoBar(scheme, _errorText(const SheetsEditException(SheetsEditError.noPermission))),
          if (!_asSheet && rows != null && (_offline || _error != null))
            _infoBar(
              scheme,
              _savedAt == null
                  ? trx('Showing the saved copy.', 'ফোনে রাখা কপি দেখাচ্ছে।')
                  : trx('Saved copy from ${DateFormat('d MMM, h:mm a').format(_savedAt!)}',
                      '${DateFormat('d MMM, h:mm a').format(_savedAt!)}-এর রাখা কপি দেখাচ্ছে'),
            ),
          if (!_asSheet && rows != null && rows.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _q = v.trim()),
                decoration: InputDecoration(
                  hintText: trx('Search in this page', 'এই পাতায় খুঁজুন'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _q.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _search.clear();
                            setState(() => _q = '');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
            ),
          Expanded(
            child: _asSheet
                ? (_web == null ? const SizedBox.shrink() : WebViewWidget(controller: _web!))
                : _tableBody(rows, scheme),
          ),
          if (_tabs.length > 1) _tabBar(scheme),
        ],
      ),
    );
  }

  Widget _infoBar(ColorScheme scheme, String text) => Container(
        width: double.infinity,
        color: scheme.tertiaryContainer,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(text, style: TextStyle(fontSize: 12, color: scheme.onTertiaryContainer)),
      );

  Widget _connectBanner(ColorScheme scheme) => Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 2),
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(Icons.edit_note_rounded, color: scheme.onSecondaryContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                trx('Want to edit or add rows? Connect your Google account.',
                    'এডিট বা নতুন সারি লিখতে চান? Google অ্যাকাউন্ট সংযোগ করুন।'),
                style: TextStyle(fontSize: 12.5, color: scheme.onSecondaryContainer),
              ),
            ),
            TextButton(onPressed: _connect, child: Text(trx('Connect', 'সংযোগ'))),
          ],
        ),
      );

  /// Google Sheets-এর মতো নিচে পাতার ট্যাব
  Widget _tabBar(ColorScheme scheme) {
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            children: [
              for (final t in _tabs)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    label: Text(t.name),
                    selected: t.gid == _gid,
                    onSelected: (_) => _selectTab(t.gid),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tableBody(List<List<String>>? rows, ColorScheme scheme) {
    if (rows == null) {
      if (_loading) return const SizedBox.shrink();
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, size: 48),
              const SizedBox(height: 12),
              Text(_error ?? '', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _loadTable,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(trx('Try again', 'আবার চেষ্টা করুন')),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return Center(child: Text(trx('This page is empty.', 'এই পাতাটা খালি।')));
    }

    final widths = _columnWidths(rows);
    const numW = 44.0;
    final total = numW + widths.fold<double>(0, (a, b) => a + b);
    final visible = _visibleRowIndexes;
    final border = BorderSide(color: scheme.outlineVariant, width: 0.6);

    Widget rowWidget(int index) {
      final r = rows[index];
      final isHeader = index == 0;
      return InkWell(
        onTap: () => _onRowTap(index),
        child: Container(
          decoration: BoxDecoration(
            color: isHeader ? scheme.primaryContainer : (index.isEven ? scheme.surfaceContainerLow : null),
            border: Border(bottom: border),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: numW,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(border: Border(right: border)),
                  child: Text(
                    '${index < _rowNums.length ? _rowNums[index] : index + 1}',
                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                  ),
                ),
                for (var c = 0; c < widths.length; c++)
                  Container(
                    width: widths[c],
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    decoration: BoxDecoration(border: Border(right: border)),
                    child: Text(
                      c < r.length ? r[c] : '',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: isHeader ? FontWeight.bold : FontWeight.normal,
                        color: isHeader ? scheme.onPrimaryContainer : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _q.isNotEmpty
                  ? trx('${visible.length - 1} matches', '${LanguageManager.toBnDigits('${visible.length - 1}')}টি মিলেছে')
                  : _canEdit
                      ? trx('${rows.length} rows · tap a row to edit', '${LanguageManager.toBnDigits('${rows.length}')}টি সারি · এডিট করতে সারিতে চাপুন')
                      : trx('${rows.length} rows · tap a row to read it in full',
                          '${LanguageManager.toBnDigits('${rows.length}')}টি সারি · পুরোটা পড়তে সারিতে চাপুন'),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        ),
        Expanded(
          child: Scrollbar(
            controller: _hScroll,
            child: SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: total,
                child: Column(
                  children: [
                    rowWidget(0), // প্রথম সারি উপরে আটকে থাকে
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: visible.length - 1,
                        itemBuilder: (_, i) => rowWidget(visible[i + 1]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RowEditResult {
  final List<String> values;
  final bool delete;
  const _RowEditResult(this.values, {this.delete = false});
}

/// একটা সারির সব ঘর এক পাতায়: কলামের নাম উপরে, নিচে লেখার ঘর।
class _RowEditor extends StatefulWidget {
  final String title;
  final List<String> labels;
  final List<String> initial;
  final bool allowDelete;
  const _RowEditor({required this.title, required this.labels, required this.initial, required this.allowDelete});

  @override
  State<_RowEditor> createState() => _RowEditorState();
}

class _RowEditorState extends State<_RowEditor> {
  late final List<TextEditingController> _ctrls = [for (final v in widget.initial) TextEditingController(text: v)];

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  ),
                  if (widget.allowDelete)
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context, _RowEditResult(const [], delete: true)),
                      icon: const Icon(Icons.delete_outline_rounded, color: Colors.red, size: 20),
                      label: Text(trx('Delete row', 'সারি মুছুন'), style: const TextStyle(color: Colors.red)),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                itemCount: _ctrls.length,
                itemBuilder: (_, c) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: _ctrls[c],
                    minLines: 1,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: widget.labels[c],
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                        child: Text(trx('Cancel', 'বাতিল')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => Navigator.pop(context, _RowEditResult([for (final c in _ctrls) c.text])),
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                        icon: const Icon(Icons.save_rounded),
                        label: Text(trx('Save', 'সেভ')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
