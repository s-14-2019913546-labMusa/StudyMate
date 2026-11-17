import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'google_sheet_routine_service.dart';
import 'language_manager.dart';

/// Google Sheet-টা অ্যাপের ভেতরেই টেবিলের মতো দেখায়।
/// শেষবার খোলা কপি ফোনে রাখে, তাই ইন্টারনেট না থাকলেও দেখা যায়।
class SheetViewerScreen extends StatefulWidget {
  final String url;
  final String title;
  const SheetViewerScreen({super.key, required this.url, required this.title});

  @override
  State<SheetViewerScreen> createState() => _SheetViewerScreenState();
}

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
  List<List<String>>? _rows;
  DateTime? _savedAt; // কখনকার কপি দেখাচ্ছি
  bool _offline = false;
  bool _loading = true;
  String? _error;
  String _q = '';
  final _search = TextEditingController();
  final _hScroll = ScrollController();

  String get _cacheKey => 'sheet_view_cache_${base64Url.encode(utf8.encode(widget.url.trim()))}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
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
      final csv = await GoogleSheetRoutineService.fetchCsvContent(widget.url);
      final now = DateTime.now();
      try {
        await prefs?.setString(_cacheKey, jsonEncode({'csv': csv, 'at': now.toIso8601String()}));
      } catch (e) {
        debugPrint('Sheet cache write failed: $e');
      }
      if (!mounted) return;
      setState(() {
        _rows = parseCsvTable(csv);
        _savedAt = now;
        _offline = false;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: trx('Reload', 'আবার আনুন'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (rows != null && (_offline || _error != null))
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
          if (rows != null && rows.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _q = v.trim()),
                decoration: InputDecoration(
                  hintText: trx('Search in the sheet', 'শিটে খুঁজুন'),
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
          Expanded(child: _body(rows, scheme)),
        ],
      ),
    );
  }

  Widget _body(List<List<String>>? rows, ColorScheme scheme) {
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
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(trx('Try again', 'আবার চেষ্টা করুন')),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return Center(child: Text(trx('This sheet is empty.', 'শিটটা খালি।')));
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
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _q.isEmpty
                      ? trx('${rows.length} rows · tap a row to read it in full',
                          '${LanguageManager.toBnDigits('${rows.length}')}টি সারি · পুরোটা পড়তে সারিতে চাপুন')
                      : trx('${visible.length - 1} matches', '${LanguageManager.toBnDigits('${visible.length - 1}')}টি মিলেছে'),
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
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
