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

/// Google Sheet অ্যাপের ভেতরেই দেখায়, দুইভাবে:
///  • টেবিল — খোঁজা, সারি পুরোটা পড়া/কপি, ফোনে রাখা কপি (অফলাইন)।
///  • শিটের মতো — Google Sheets-এ যেমন আছে হুবহু (রং, মার্জ করা ঘর), ইন্টারনেট লাগে।
/// নিচের ট্যাব দিয়ে শিটের এক পাতা থেকে আরেক পাতায় যাওয়া যায়।
class SheetViewerScreen extends StatefulWidget {
  final String url;
  final String title;
  const SheetViewerScreen({super.key, required this.url, required this.title});

  @override
  State<SheetViewerScreen> createState() => _SheetViewerScreenState();
}

/// শিটের একটা পাতা (ট্যাব)।
class SheetTab {
  final String name;
  final String gid;
  const SheetTab(this.name, this.gid);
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
    tabs.add(SheetTab(_unescapeJs(m.group(1)!).replaceAll('_', ' '), gid));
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

/// CSV লেখাকে সারি/ঘরে ভাগ করে। কোটেশনের ভেতরের কমা ও নতুন লাইনও ঠিক রাখে।
List<List<String>> parseCsvTable(String csv) {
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

  // পুরো খালি সারি আর ডানদিকের খালি কলাম বাদ
  final kept = rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
  var width = 0;
  for (final r in kept) {
    for (var c = r.length - 1; c >= 0; c--) {
      if (r[c].trim().isNotEmpty) {
        if (c + 1 > width) width = c + 1;
        break;
      }
    }
  }
  return [
    for (final r in kept) [for (var c = 0; c < width; c++) c < r.length ? r[c].trim() : ''],
  ];
}

class _SheetViewerScreenState extends State<SheetViewerScreen> {
  static const _modePrefKey = 'sheet_view_mode_v1'; // 'table' বা 'sheet'

  late final String? _sheetId = sheetIdFromUrl(widget.url);
  List<SheetTab> _tabs = const [];
  String? _gid; // এখন কোন পাতা খোলা
  bool _asSheet = false; // true = Google Sheets-এর মতো

  List<List<String>>? _rows;
  DateTime? _savedAt; // কখনকার কপি দেখাচ্ছি
  bool _offline = false;
  bool _loading = true;
  String? _error;
  String _q = '';
  final _search = TextEditingController();
  final _hScroll = ScrollController();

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
  String _key(String what) => 'sheet_view_${what}_${base64Url.encode(utf8.encode('${_sheetId ?? widget.url.trim()}|${_gid ?? ''}'))}';
  String get _tabsKey => 'sheet_view_tabs_${_sheetId ?? widget.url.trim()}';

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _asSheet = prefs.getString(_modePrefKey) == 'sheet';
      final cachedTabs = prefs.getString(_tabsKey);
      if (cachedTabs != null) {
        _tabs = [
          for (final t in jsonDecode(cachedTabs) as List) SheetTab(t['n'] as String, t['g'] as String),
        ];
      }
    } catch (e) {
      debugPrint('Sheet viewer prefs failed: $e');
    }
    _gid ??= _tabs.isNotEmpty ? _tabs.first.gid : null;
    if (mounted) setState(() {});
    _loadTabs();
    if (_asSheet) {
      _openWeb();
    } else {
      _loadTable();
    }
  }

  Future<void> _loadTabs() async {
    if (_sheetId == null) return;
    try {
      final res = await http
          .get(Uri.parse('https://docs.google.com/spreadsheets/d/$_sheetId/htmlview'))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final tabs = parseSheetTabs(utf8.decode(res.bodyBytes));
      if (tabs.isEmpty || !mounted) return;
      setState(() {
        _tabs = tabs;
        _gid ??= tabs.first.gid;
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tabsKey, jsonEncode([for (final t in tabs) {'n': t.name, 'g': t.gid}]));
    } catch (e) {
      debugPrint('Sheet tabs failed: $e');
    }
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
      final cached = prefs.getString(_key('csv'));
      if (cached != null && _rows == null) {
        final m = jsonDecode(cached) as Map<String, dynamic>;
        setState(() {
          _rows = parseCsvTable(m['csv'] as String);
          _savedAt = DateTime.tryParse(m['at'] as String? ?? '');
          _offline = true;
        });
      }
    } catch (e) {
      debugPrint('Sheet cache read failed: $e');
    }

    try {
      final csv = await GoogleSheetRoutineService.fetchCsvContent(_csvSource);
      final now = DateTime.now();
      try {
        await prefs?.setString(_key('csv'), jsonEncode({'csv': csv, 'at': now.toIso8601String()}));
      } catch (e) {
        debugPrint('Sheet cache write failed: $e');
      }
      if (!mounted || gidAtStart != _gid) return; // এর মধ্যে অন্য পাতায় গেলে বাদ
      setState(() {
        _rows = parseCsvTable(csv);
        _savedAt = now;
        _offline = false;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gidAtStart != _gid) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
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
    } else if (_rows == null) {
      _loadTable();
    }
  }

  void _selectTab(String gid) {
    if (gid == _gid) return;
    setState(() {
      _gid = gid;
      _rows = null;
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
    _loadTabs();
  }

  Future<void> _openInSheetsApp() async {
    final link = _sheetId == null
        ? widget.url
        : 'https://docs.google.com/spreadsheets/d/$_sheetId/edit${_gid == null ? '' : '#gid=$_gid'}';
    final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('Could not open Google Sheets.', 'Google Sheets খোলা যায়নি।'))));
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
      for (var c = 0; c < cols; c++) {
        final longestLine = r[c].split('\n').fold<int>(0, (m, l) => l.length > m ? l.length : m);
        final w = (longestLine * 8.0 + 20).clamp(70.0, 240.0);
        if (w > widths[c]) widths[c] = w;
      }
    }
    return widths;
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
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(trx('Copied ✓', 'কপি হয়েছে ✓')), duration: const Duration(seconds: 2)));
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
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'app',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.open_in_new_rounded),
                  title: Text(trx('Open in Google Sheets (edit)', 'Google Sheets-এ খুলুন (এডিট)')),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, icon: const Icon(Icons.grid_on_rounded), label: Text(trx('As in Sheets', 'শিটের মতো'))),
                  ButtonSegment(value: false, icon: const Icon(Icons.table_rows_rounded), label: Text(trx('Simple table', 'সহজ টেবিল'))),
                ],
                selected: {_asSheet},
                onSelectionChanged: (s) => _setMode(s.first),
              ),
            ),
          ),
          if (busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
          if (!_asSheet && rows != null && (_offline || _error != null))
            Container(
              width: double.infinity,
              color: scheme.tertiaryContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                _savedAt == null
                    ? trx('Showing the saved copy.', 'ফোনে রাখা কপি দেখাচ্ছে।')
                    : trx('Saved copy from ${DateFormat('d MMM, h:mm a').format(_savedAt!)}',
                        '${DateFormat('d MMM, h:mm a').format(_savedAt!)}-এর রাখা কপি দেখাচ্ছে'),
                style: TextStyle(fontSize: 12, color: scheme.onTertiaryContainer),
              ),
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
        onTap: () => _showRow(index),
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
                  child: Text('${index + 1}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                ),
                for (var c = 0; c < r.length; c++)
                  Container(
                    width: widths[c],
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    decoration: BoxDecoration(border: Border(right: border)),
                    child: Text(
                      r[c],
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
              _q.isEmpty
                  ? trx('${rows.length} rows · tap a row to read it in full',
                      '${LanguageManager.toBnDigits('${rows.length}')}টি সারি · পুরোটা পড়তে সারিতে চাপুন')
                  : trx('${visible.length - 1} matches', '${LanguageManager.toBnDigits('${visible.length - 1}')}টি মিলেছে'),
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
                        padding: const EdgeInsets.only(bottom: 24),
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
