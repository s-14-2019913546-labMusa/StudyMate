import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studymate/google_sheet_routine_service.dart';
import 'package:studymate/study_habits_service.dart';

void main() {
  List<Map<String, String>> parse(String csv) => GoogleSheetRoutineService.parseCsvToRows(csv);

  test('syllabus tracker page is not a routine', () {
    expect(parse(File('test/fixtures/syllabus_bangla.csv').readAsStringSync()), isEmpty);
  });

  test('syllabus with a completed date is still not a routine', () {
    expect(parse('টপিক,প্রস্তুতি %,সম্পন্ন করার তারিখ\nচর্যাপদ,85%,2026-11-18\n'), isEmpty);
  });

  test('blank first line or banner gives no blank tasks', () {
    expect(parse(',,,\n,BCS Dashboard,,\nমোট,৩০,,\n'), isEmpty);
    expect(parse('Back to Home,,\nবাংলা,৩০,\n'), isEmpty);
  });

  test('normal routine with dates still works', () {
    final r = parse('Date,Subject,Topic,Start,End\n2026-12-22,English,Vocabulary,8:00,9:00\n');
    expect(r.single['subject'], 'English');
    expect(r.single['topic'], 'Vocabulary');
    expect(r.single['date'], '2026-12-22');
  });

  test('Bengali routine below a banner still works', () {
    final r = parse('আমার রুটিন,,\nতারিখ,বিষয়,সময়\n2026-12-22,গণিত,60\n2026-12-23,ইংরেজি,90\n');
    expect(r.map((e) => e['subject']), ['গণিত', 'ইংরেজি']);
  });

  test('both ways of typing the letter in the subject header work', () {
    for (final ya in ['\u09DF', '\u09AF\u09BC']) {
      expect(parse('তারিখ,বিষ$ya\n2026-12-22,গণিত\n').single['subject'], 'গণিত');
    }
  });

  test('sheet without a date column still works, empty rows dropped', () {
    final r = parse('Subject,Topic,Duration\nMath,Algebra,60\n,,45\n');
    expect(r.length, 1);
    expect(r.single['subject'], 'Math');
  });

  test('goal hours text', () {
    expect(StudyHabitsService.goalHoursText(240), '4');
    expect(StudyHabitsService.goalHoursText(210), '3.5');
    expect(StudyHabitsService.goalHoursText(600), '10');
    expect(StudyHabitsService.goalHoursText(30), '0.5');
  });
}
