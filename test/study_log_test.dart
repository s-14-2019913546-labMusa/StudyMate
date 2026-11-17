import 'package:flutter_test/flutter_test.dart';
import 'package:studymate/study_log.dart';

void main() {
  final now = DateTime(2026, 11, 18, 20, 0);
  StudyLogEntry? p(String s) => StudyLogParser.parse(s, now: now);

  group('study log', () {
    test('এখন ২ ঘণ্টা ইংরেজি পড়লাম- শেষ', () {
      final e = p('এখন ২ ঘণ্টা ইংরেজি পড়লাম- শেষ')!;
      expect(e.subject, 'ইংরেজি');
      expect(e.topic, '');
      expect(e.minutes, 120);
      expect(e.status, StudyLogParser.statusDone);
      expect(e.end, now);
      expect(e.start, DateTime(2026, 11, 18, 18, 0));
    });

    test('topic and partial status', () {
      final e = p('ইংরেজি ১ ঘণ্টা ৩০ মিনিট পড়েছি, টপিক: Tense, অর্ধেক হয়েছে')!;
      expect(e.subject, 'ইংরেজি');
      expect(e.topic, 'tense');
      expect(e.minutes, 90);
      expect(e.status, StudyLogParser.statusPartial);
    });

    test('দেড় ঘণ্টা with dashes', () {
      final e = p('গণিত দেড় ঘণ্টা পড়লাম - সূচক ও লগারিদম - শেষ')!;
      expect(e.subject, 'গণিত');
      expect(e.topic, 'সূচক ও লগারিদম');
      expect(e.minutes, 90);
    });

    test('known subject first, rest is the topic', () {
      final e = p('বাংলা ব্যাকরণ সন্ধি ৪৫ মিনিট পড়লাম')!;
      expect(e.subject, 'বাংলা');
      expect(e.topic, 'ব্যাকরণ সন্ধি');
      expect(e.minutes, 45);
    });

    test('English sentence', () {
      final e = p('studied math 45 min algebra done')!;
      expect(e.subject, 'math');
      expect(e.topic, 'algebra');
      expect(e.minutes, 45);
      expect(e.status, StudyLogParser.statusDone);
    });

    test('past + কাল = yesterday', () {
      final e = p('কাল রাতে বাংলা ২ ঘণ্টা পড়েছিলাম')!;
      expect(e.subject, 'বাংলা');
      expect(e.start.day, 17);
    });

    test('clock range gives the minutes', () {
      final e = p('সকাল ৮টা থেকে ১০টা পর্যন্ত বিজ্ঞান পড়লাম')!;
      expect(e.subject, 'বিজ্ঞান');
      expect(e.minutes, 120);
      expect(e.start, DateTime(2026, 11, 18, 8, 0));
    });

    test('chapter numbers stay in the topic', () {
      final e = p('লগ: পদার্থ - অধ্যায় 3 - ৩০ মিনিট')!;
      expect(e.subject, 'পদার্থ');
      expect(e.topic, contains('3'));
      expect(e.minutes, 30);
    });

    test('plans for the future are not logs', () {
      expect(p('কাল ৭টায় গণিত ২ ঘণ্টা'), isNull);
      expect(p('গণিত ২০ মিনিট পিছাও'), isNull);
      expect(p('এখন কী পড়ব'), isNull);
      expect(p('ইংরেজি শেষ'), isNull); // সময় নেই → লগ নয়
    });
  });

  group('sheet commands', () {
    SheetCommand? c(String s) => StudyLogParser.parseSheetCommand(s);

    test('routine from sheet', () {
      expect(c('শিট থেকে কালকের রুটিন বসাও')!.dayOffset, 1);
      expect(c('শিট থেকে আজকের রুটিন সেট করো')!.dayOffset, 0);
      expect(c('শিটের পরশুর রুটিন আনো')!.dayOffset, 2);
      expect(c('শিট থেকে এই সপ্তাহের রুটিন বসাও')!.days, 7);
      expect(c('load routine from sheet for tomorrow')!.dayOffset, 1);
    });

    test('mark status', () {
      final a = c('ইংরেজি শেষ')!;
      expect(a.type, SheetCommandType.markInSheet);
      expect(a.subject, 'ইংরেজি');
      expect(a.status, StudyLogParser.statusDone);
      final b = c('শিটে গণিত অর্ধেক হয়েছে লিখো')!;
      expect(b.subject, 'গণিত');
      expect(b.status, StudyLogParser.statusPartial);
      expect(c('ইংরেজি শেষ করলাম')!.subject, 'ইংরেজি');
    });

    test('other commands', () {
      expect(c('লগ শিট বদলাও')!.type, SheetCommandType.chooseLogSheet);
      expect(c('আজ কত পড়লাম')!.type, SheetCommandType.todayLog);
    });

    test('ordinary chat is left alone', () {
      expect(c('কালকের প্ল্যান'), isNull);
      expect(c('মন বসে না, অনুপ্রেরণা দাও'), isNull);
      expect(c('২ ঘণ্টা ইংরেজি পড়লাম শেষ'), isNull); // এটা লগ
    });
  });
}
