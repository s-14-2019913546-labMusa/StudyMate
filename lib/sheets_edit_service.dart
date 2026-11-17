import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/sheets/v4.dart' as sheets;

import 'google_drive_service.dart' show GoogleAuthClient;

/// অ্যাপ থেকে Google Sheet পড়া ও লেখা (Google Sheets API, ফ্রি)।
/// ইউজার একবার নিজের Google অ্যাকাউন্টে অনুমতি দেয়; তারপর যে শিটে তার
/// এডিট করার অনুমতি আছে সেটা অ্যাপ থেকেই বদলানো যায়।
class SheetsEditService {
  static const scope = sheets.SheetsApi.spreadsheetsScope;
  static final GoogleSignIn _gsi = GoogleSignIn(scopes: [scope]);

  /// এখন সংযুক্ত অ্যাকাউন্টের ইমেইল (না থাকলে null)
  static String? get email => _gsi.currentUser?.email;

  /// আগে অনুমতি দেওয়া থাকলে চুপচাপ সংযোগ করে। প্রশ্ন করে না।
  static Future<bool> connectSilently() async {
    try {
      final acc = _gsi.currentUser ?? await _gsi.signInSilently(suppressErrors: true);
      return acc != null;
    } catch (e) {
      debugPrint('Sheets silent sign-in failed: $e');
      return false;
    }
  }

  /// Google-এর অনুমতির পাতা দেখিয়ে সংযোগ করে। বাতিল করলে false।
  static Future<bool> connect() async {
    final acc = _gsi.currentUser ?? await _gsi.signIn();
    if (acc == null) return false;
    return _gsi.requestScopes([scope]);
  }

  /// অন্য অ্যাকাউন্ট বাছার জন্য এই সংযোগ ছেড়ে দেয় (অ্যাপের লগইন থাকে)।
  static Future<void> signOut() async {
    try {
      await _gsi.signOut();
    } catch (e) {
      debugPrint('Sheets sign-out failed: $e');
    }
  }

  static Future<sheets.SheetsApi> _api() async {
    final acc = _gsi.currentUser ?? await _gsi.signInSilently(suppressErrors: true);
    if (acc == null) throw const SheetsEditException(SheetsEditError.notConnected);
    return sheets.SheetsApi(GoogleAuthClient(await acc.authHeaders));
  }

  static Future<T> _run<T>(Future<T> Function(sheets.SheetsApi api) body) async {
    try {
      return await body(await _api());
    } on sheets.DetailedApiRequestError catch (e) {
      debugPrint('Sheets API ${e.status}: ${e.message}');
      if (e.status == 403) throw const SheetsEditException(SheetsEditError.noPermission);
      if (e.status == 404) throw const SheetsEditException(SheetsEditError.notFound);
      if (e.status == 401) throw const SheetsEditException(SheetsEditError.notConnected);
      throw SheetsEditException(SheetsEditError.other, e.message);
    }
  }

  /// A1 লেখায় শিটের নাম: 'নাম'  (নামের ভেতরের ' দুবার)
  static String quoteTitle(String title) => "'${title.replaceAll("'", "''")}'";

  /// কলাম নম্বর (0 থেকে) → A, B, … Z, AA …
  static String columnLetter(int index) {
    var n = index + 1;
    final sb = StringBuffer();
    while (n > 0) {
      final r = (n - 1) % 26;
      sb.write(String.fromCharCode(65 + r));
      n = (n - 1) ~/ 26;
    }
    return sb.toString().split('').reversed.join();
  }

  /// শিটের সব পাতা: (নাম, gid)
  static Future<List<({String title, String gid})>> tabs(String spreadsheetId) => _run((api) async {
        final s = await api.spreadsheets.get(spreadsheetId, $fields: 'sheets.properties(sheetId,title)');
        return [
          for (final sh in s.sheets ?? const <sheets.Sheet>[])
            (title: sh.properties?.title ?? '', gid: '${sh.properties?.sheetId ?? 0}'),
        ];
      });

  /// একটা পাতার সব ঘর (যেমন দেখা যায় তেমন লেখা), সারি নম্বর ঠিক রেখে।
  static Future<List<List<String>>> values(String spreadsheetId, String title) => _run((api) async {
        final r = await api.spreadsheets.values.get(spreadsheetId, quoteTitle(title));
        return [
          for (final row in r.values ?? const <List<Object?>>[]) [for (final c in row) c?.toString() ?? ''],
        ];
      });

  /// শুধু বদলানো ঘরগুলো লেখে, যাতে অন্য ঘরের সূত্র (formula) নষ্ট না হয়।
  /// [cells]: কলাম নম্বর (0 থেকে) → নতুন লেখা। [rowNumber] শিটের আসল সারি নম্বর (1 থেকে)।
  static Future<void> updateCells(String spreadsheetId, String title, int rowNumber, Map<int, String> cells) {
    if (cells.isEmpty) return Future.value();
    return _run((api) async {
      await api.spreadsheets.values.batchUpdate(
        sheets.BatchUpdateValuesRequest(
          valueInputOption: 'USER_ENTERED',
          data: [
            for (final e in cells.entries)
              sheets.ValueRange(
                range: '${quoteTitle(title)}!${columnLetter(e.key)}$rowNumber',
                values: [
                  [e.value],
                ],
              ),
          ],
        ),
        spreadsheetId,
      );
    });
  }

  /// শেষে নতুন সারি যোগ করে; নতুন সারির নম্বর ফেরত দেয় (জানা না গেলে null)।
  static Future<int?> appendRow(String spreadsheetId, String title, List<String> row) => _run((api) async {
        final res = await api.spreadsheets.values.append(
          sheets.ValueRange(values: [row]),
          spreadsheetId,
          '${quoteTitle(title)}!A1',
          valueInputOption: 'USER_ENTERED',
          insertDataOption: 'INSERT_ROWS',
        );
        final range = res.updates?.updatedRange ?? '';
        final m = RegExp(r'![A-Z]+(\d+)').firstMatch(range);
        return m == null ? null : int.parse(m.group(1)!);
      });

  /// [title] নামের পাতা না থাকলে বানায়, প্রথম সারিতে [header] লেখে। পাতার gid ফেরত দেয়।
  static Future<String> ensureTab(String spreadsheetId, String title, List<String> header) async {
    final existing = (await tabs(spreadsheetId)).where((t) => t.title == title).firstOrNull;
    if (existing != null) {
      final rows = await values(spreadsheetId, title);
      if (rows.isEmpty || rows.first.every((c) => c.trim().isEmpty)) {
        await updateCells(spreadsheetId, title, 1, {for (var i = 0; i < header.length; i++) i: header[i]});
      }
      return existing.gid;
    }
    final gid = await _run((api) async {
      final res = await api.spreadsheets.batchUpdate(
        sheets.BatchUpdateSpreadsheetRequest(requests: [
          sheets.Request(
            addSheet: sheets.AddSheetRequest(
              properties: sheets.SheetProperties(
                title: title,
                gridProperties: sheets.GridProperties(frozenRowCount: 1),
              ),
            ),
          ),
        ]),
        spreadsheetId,
      );
      return '${res.replies?.first.addSheet?.properties?.sheetId ?? 0}';
    });
    await updateCells(spreadsheetId, title, 1, {for (var i = 0; i < header.length; i++) i: header[i]});
    return gid;
  }

  /// একটা সারি পুরো মুছে দেয় (নিচের সারিগুলো উপরে উঠে আসে)।
  static Future<void> deleteRow(String spreadsheetId, String gid, int rowNumber) => _run((api) async {
        await api.spreadsheets.batchUpdate(
          sheets.BatchUpdateSpreadsheetRequest(requests: [
            sheets.Request(
              deleteDimension: sheets.DeleteDimensionRequest(
                range: sheets.DimensionRange(
                  sheetId: int.parse(gid),
                  dimension: 'ROWS',
                  startIndex: rowNumber - 1,
                  endIndex: rowNumber,
                ),
              ),
            ),
          ]),
          spreadsheetId,
        );
      });
}

enum SheetsEditError { notConnected, noPermission, notFound, other }

class SheetsEditException implements Exception {
  final SheetsEditError kind;
  final String? detail;
  const SheetsEditException(this.kind, [this.detail]);

  @override
  String toString() => 'SheetsEditException($kind, $detail)';
}
