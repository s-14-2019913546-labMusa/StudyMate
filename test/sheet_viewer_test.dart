import 'package:flutter_test/flutter_test.dart';
import 'package:studymate/sheet_viewer_screen.dart';
import 'package:studymate/sheets_edit_service.dart';

void main() {
  test('quoted commas, quotes and line breaks stay in one cell', () {
    const csv = 'তারিখ,বিষয়,নোট\r\n'
        '১৮/১১,গণিত,"বীজগণিত, অধ্যায় ২"\r\n'
        '১৯/১১,English,"line one\nline two"\r\n'
        '২০/১১,বাংলা,"সে বলল ""পড়ো"""\r\n';
    final rows = parseCsvTable(csv);
    expect(rows.length, 4);
    expect(rows[1][2], 'বীজগণিত, অধ্যায় ২');
    expect(rows[2][2], 'line one\nline two');
    expect(rows[3][2], 'সে বলল "পড়ো"');
  });

  test('tab names and gids are read from the htmlview page', () {
    const html = r'items.push({name: "BCS_Study_Tracker", pageUrl: "https:\/\/docs.google.com\/x?headers\x3dtrue&gid=0", gid: "0",initialSheet: true});'
        r'items.push({name: "বাংলা_ভাষা_ও_সাহিত্য", pageUrl: "https:\/\/docs.google.com\/x?gid=101", gid: "101"});'
        r'items.push({name: "Q\x26A", pageUrl: "u", gid: "7"});';
    final tabs = parseSheetTabs(html);
    expect(tabs.map((t) => t.gid), ['0', '101', '7']);
    expect(tabs[0].name, 'BCS Study Tracker');
    expect(tabs[1].name, 'বাংলা ভাষা ও সাহিত্য');
    expect(tabs[2].name, 'Q&A');
  });

  test('sheet id and gid come out of a normal link', () {
    const url = 'https://docs.google.com/spreadsheets/d/abc_123-X/edit#gid=105';
    expect(sheetIdFromUrl(url), 'abc_123-X');
    expect(gidFromUrl(url), '105');
  });

  test('real sheet row numbers survive dropped empty rows', () {
    final c = compactRows([
      ['তারিখ', 'বিষয়'],
      ['', ''],
      ['১৮/১১', 'গণিত'],
      [],
      ['১৯/১১'],
    ]);
    expect(c.rowNums, [1, 3, 5]);
    expect(c.rows.last, ['১৯/১১', '']);
  });

  test('column letters and sheet names for A1 ranges', () {
    expect(SheetsEditService.columnLetter(0), 'A');
    expect(SheetsEditService.columnLetter(25), 'Z');
    expect(SheetsEditService.columnLetter(26), 'AA');
    expect(SheetsEditService.columnLetter(27), 'AB');
    expect(SheetsEditService.quoteTitle("Ali's plan"), "'Ali''s plan'");
  });

  test('empty rows and empty right-hand columns are dropped', () {
    const csv = 'a,b,,\n,,,\n1,2,,\n';
    final rows = parseCsvTable(csv);
    expect(rows, [
      ['a', 'b'],
      ['1', '2'],
    ]);
  });
}
