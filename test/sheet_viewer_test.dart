import 'package:flutter_test/flutter_test.dart';
import 'package:studymate/sheet_viewer_screen.dart';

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

  test('empty rows and empty right-hand columns are dropped', () {
    const csv = 'a,b,,\n,,,\n1,2,,\n';
    final rows = parseCsvTable(csv);
    expect(rows, [
      ['a', 'b'],
      ['1', '2'],
    ]);
  });
}
