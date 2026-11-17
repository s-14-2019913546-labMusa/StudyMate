import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:studymate/sheet_viewer_screen.dart' show parseCsvRaw;
import 'package:studymate/study_log_service.dart';

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  test('finds a topic in the real BCS syllabus page (no date column)', () {
    final rows = parseCsvRaw(File('test/fixtures/syllabus_bangla.csv').readAsStringSync());
    final hits = SheetRoutineBridge.locate(rows, '2026-11-18', subject: 'চর্যাপদ', tabTitle: 'বাংলা_ভাষা_ও_সাহিত্য');
    expect(hits.length, 1);
    expect(hits.first.routine, isFalse);
    expect(hits.first.row, 6);
    expect(hits.first.label, contains('চর্যাপদ'));

    // বিষয় + টপিক: পাতার নাম বিষয়ের সাথে মিললে বেশি নম্বর
    final h2 = SheetRoutineBridge.locate(rows, '2026-11-18', subject: 'বাংলা', topic: 'মঙ্গলকাব্য', tabTitle: 'বাংলা_ভাষা_ও_সাহিত্য');
    expect(h2.single.row, 7);
    expect(h2.single.score, greaterThan(1));
  });

  test('routine sheet: date + subject', () {
    final rows = [
      ['তারিখ', 'বিষয়', 'শুরু', 'শেষ', 'অবস্থা'],
      ['১৮/১১/২০২৬', 'ইংরেজি', '৮:০০', '১০:০০', ''],
      ['১৮/১১/২০২৬', 'গণিত', '১১:০০', '১২:০০', ''],
      ['19/11/2026', 'ইংরেজি', '8:00', '10:00', ''],
    ];
    final h = SheetRoutineBridge.locate(rows, '2026-11-18', subject: 'english');
    expect(h.single.row, 2);
    expect(h.single.routine, isTrue);
  });

  test('sheet dates in Bengali digits and other formats', () {
    expect(SheetRoutineBridge.parseDate('১৮/১১/২০২৬'), DateTime(2026, 11, 18));
    expect(SheetRoutineBridge.parseDate('2026-11-18'), DateTime(2026, 11, 18));
    expect(SheetRoutineBridge.parseDate('18 Nov 2026'), DateTime(2026, 11, 18));
    expect(SheetRoutineBridge.parseDate('মধ্যযুগ'), isNull);
    expect(SheetRoutineBridge.parseDate(''), isNull);
  });
}
