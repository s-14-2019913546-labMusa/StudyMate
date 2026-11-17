import 'package:flutter_test/flutter_test.dart';
import 'package:studymate/bot_commands.dart';

void main() {
  final now = DateTime(2026, 11, 18, 20, 0); // বুধবার রাত ৮টা
  BotCommand? p(String s) => BotCommandParser.parse(s, now: now);

  group('reminders', () {
    test('in 30 minutes', () {
      final c = p('৩০ মিনিট পরে মনে করিয়ে দিও পানি খেতে')!;
      expect(c.type, BotCmd.reminderAdd);
      expect(c.at, DateTime(2026, 11, 18, 20, 30));
      expect(c.text, 'পানি খেতে');
    });
    test('at a clock time', () {
      final c = p('রাত ১০টায় মনে করাবে ব্যাগ গোছাতে')!;
      expect(c.at, DateTime(2026, 11, 18, 22, 0));
      expect(c.text, 'ব্যাগ গোছাতে');
    });
    test('tomorrow morning', () {
      final c = p('কাল সকাল ৮টায় মনে করিয়ে দিও বই কিনতে')!;
      expect(c.at, DateTime(2026, 11, 19, 8, 0));
    });
    test('english', () {
      final c = p('remind me in 20 min to call mom')!;
      expect(c.at, DateTime(2026, 11, 18, 20, 20));
      expect(c.text, contains('call mom'));
    });
    test('list / cancel', () {
      expect(p('রিমাইন্ডার দেখাও')!.type, BotCmd.reminderList);
      expect(p('রিমাইন্ডার বাদ দাও')!.type, BotCmd.reminderCancel);
    });
  });

  group('sleep', () {
    test('bed and wake', () {
      final c = p('রাত ১১টায় ঘুমাব, সকাল ৬টায় উঠব')!;
      expect(c.type, BotCmd.sleepSet);
      expect(c.at, DateTime(2026, 11, 18, 23, 0));
      expect(c.at2, DateTime(2026, 11, 19, 6, 0));
    });
    test('bed time without রাত', () {
      final c = p('১১টায় ঘুমাব')!;
      expect(c.at, DateTime(2026, 11, 18, 23, 0));
    });
    test('alarm', () {
      expect(p('অ্যালার্ম ৫:৩০ করো')!.at, DateTime(2026, 11, 19, 5, 30));
      expect(p('কাল অ্যালার্ম বন্ধ')!.type, BotCmd.alarmOff);
    });
    test('task alarm is not the sleep alarm', () {
      final c = p('গণিতের অ্যালার্ম বন্ধ')!;
      expect(c.type, BotCmd.taskAlarm);
      expect(c.subject, 'গণিত');
      expect(c.flag, isFalse);
    });
    test('now / woke / history', () {
      expect(p('ঘুমাতে যাচ্ছি')!.type, BotCmd.sleepNow);
      expect(p('ঘুম থেকে উঠলাম')!.type, BotCmd.sleepWake);
      expect(p('গত সপ্তাহে কত ঘুমিয়েছি')!.type, BotCmd.sleepHistory);
    });
  });

  group('settings', () {
    test('language, theme, text', () {
      expect(p('ভাষা ইংরেজি করো')!.value, 'en');
      expect(p('switch to bangla language')!.value, 'bn');
      expect(p('ডার্ক মোড চালু করো')!.value, 'dark');
      expect(p('লাইট থিম দাও')!.value, 'light');
      expect(p('লেখা বড় করো')!.value, 'bigger');
      expect(p('লেখা স্বাভাবিক করো')!.value, 'normal');
    });
    test('summary, focus screen, sound', () {
      final s = p('রাতের সারাংশ ১০টায় পাঠাও')!;
      expect(s.type, BotCmd.nightlySummary);
      expect(s.at!.hour, 22);
      expect(p('রাতের সারাংশ বন্ধ করো')!.flag, isFalse);
      expect(p('শুরুর ফোকাস স্ক্রিন বন্ধ করো')!.value, 'off');
      expect(p('অ্যাপের শব্দ বন্ধ করো')!.type, BotCmd.sound);
      expect(p('ভাইব্রেশন চালু করো')!.flag, isTrue);
    });
  });

  group('prayer, dictionary, news', () {
    test('prayer', () {
      expect(p('পরের নামাজ কখন')!.type, BotCmd.nextPrayer);
      final r = p('আসরের ১০ মিনিট আগে মনে করিয়ে দিও')!;
      expect(r.type, BotCmd.prayerReminder);
      expect(r.subject, 'Asr');
      expect(r.n, 10);
    });
    test('dictionary', () {
      expect(p('diligent মানে কী')!.subject, 'diligent');
      expect(p('meaning of persistent')!.subject, 'persistent');
    });
    test('news', () => expect(p('আজকের খবর')!.type, BotCmd.news));
  });

  group('social', () {
    test('message a friend', () {
      final c = p('রাকিবকে লিখো: কাল পড়তে বসবি?')!;
      expect(c.type, BotCmd.sendMessage);
      expect(c.subject, 'রাকিব');
      expect(c.text, 'কাল পড়তে বসবি?');
      final e = p('message Hasib: Are you coming?')!;
      expect(e.subject, 'hasib');
      expect(e.text, 'Are you coming?');
    });
    test('rank, unread, requests, forum, room', () {
      expect(p('লিডারবোর্ডে আমি কত নম্বরে')!.type, BotCmd.myRank);
      expect(p('নতুন মেসেজ আছে?')!.type, BotCmd.unread);
      expect(p('ফ্রেন্ড রিকোয়েস্ট আছে?')!.type, BotCmd.friendRequests);
      expect(p('ফোরামে প্রশ্ন করো: চর্যাপদ কে আবিষ্কার করেন?')!.text, 'চর্যাপদ কে আবিষ্কার করেন?');
      expect(p('স্টাডি রুম খোলো')!.type, BotCmd.openStudyRoom);
    });
  });

  group('sheet', () {
    test('mode and open', () {
      expect(p('শিট বন্ধ করো')!.value, 'off');
      expect(p('শিট চালু করো')!.value, 'full');
      expect(p('শুধু লগ শিটে রাখো')!.value, 'log');
      expect(p('BCS শিট খোলো')!.subject, 'bcs');
    });
  });

  group('routine extras', () {
    test('start a task', () {
      expect(p('গণিত শুরু করছি')!.subject, 'গণিত');
      expect(p('start english')!.subject, 'english');
    });
    test('weekly add and remove', () {
      final a = p('প্রতি শনিবার সকাল ৮টায় গণিত ২ ঘণ্টা')!;
      expect(a.type, BotCmd.weeklyAdd);
      expect(a.weekdays, [DateTime.saturday]);
      expect(a.subject, 'গণিত');
      expect(a.at!.hour, 8);
      expect(a.at2!.difference(a.at!).inMinutes, 120);
      final r = p('শনিবারের সাপ্তাহিক রুটিন থেকে গণিত বাদ দাও')!;
      expect(r.type, BotCmd.weeklyRemove);
      expect(r.subject, 'গণিত');
      expect(p('প্রতিদিন রাত ৯টায় ইংরেজি ১ ঘণ্টা')!.weekdays.length, 7);
    });
    test('topic and note', () {
      final c = p('গণিতের টপিক: সূচক ও লগারিদম')!;
      expect(c.type, BotCmd.taskTopic);
      expect(c.subject, 'গণিত');
      expect(c.text, 'সূচক ও লগারিদম');
      expect(p('ইংরেজির নোট: Tense আবার দেখতে হবে')!.value, 'note');
    });
    test('past summary', () {
      expect(p('গত সপ্তাহে কী কী বাকি ছিল')!.n, 7);
      expect(p('গতকাল কী বাকি ছিল')!.n, 1);
    });
  });

  group('one-time alarms and timers (owner\'s real messages)', () {
    test('2 মিনিটের জন্য এলার্ম সেট করো এখন', () {
      final c = p('2 মিনিটের জন্য এলার্ম সেট করো এখন')!;
      expect(c.type, BotCmd.reminderAdd);
      expect(c.value, 'alarm');
      expect(c.at, DateTime(2026, 11, 18, 20, 2));
    });
    test('timer', () {
      final c = p('১০ মিনিটের টাইমার দাও')!;
      expect(c.value, 'alarm');
      expect(c.at, DateTime(2026, 11, 18, 20, 10));
    });
    test('night alarm does not touch the morning wake time', () {
      final c = p('রাত ১টায় অ্যালার্ম দাও')!;
      expect(c.type, BotCmd.reminderAdd);
      expect(c.at, DateTime(2026, 11, 19, 1, 0));
    });
    test('morning alarm sets the wake time', () {
      expect(p('সকাল ৬টার অ্যালার্ম দাও')!.type, BotCmd.alarmSet);
      expect(p('অ্যালার্ম ৫:৩০ করো')!.type, BotCmd.alarmSet);
    });
  });

  group('Banglish and phonetic keyboard', () {
    test('banglish to bangla', () {
      expect(BotCommandParser.banglish('kal k sokal 7tay englush porbo'), 'কাল সকাল 7টায় englush পড়ব');
      expect(BotCommandParser.banglish('remind me in 20 min to call mom'), 'remind me in 20 min to call mom');
      expect(BotCommandParser.banglish('ekhon ki porbo'), 'এখন কী পড়ব');
    });
    test('phonetic "text bigger"', () => expect(p('টেক্সট বিজ্ঞের')!.value, 'bigger'));
  });

  group('leaves other bot commands alone', () {
    for (final s in [
      'কাল ৭টায় গণিত ২ ঘণ্টা',
      'রসায়ন বাদ দাও',
      'ইংরেজিটা ৯টায় সরাও',
      'গণিত ২০ মিনিট পিছাও',
      'এখন কী পড়ব',
      'কালকের প্ল্যান',
      'এখন ২ ঘণ্টা ইংরেজি পড়লাম - শেষ',
      'ইংরেজি শেষ',
      'শিট থেকে কালকের রুটিন বসাও',
      'লগ শিট বদলাও',
      'শিটে গণিত শেষ লিখো',
      'আজ কত পড়লাম',
      'নজরুল',
      'ঘুম পাচ্ছে',
    ]) {
      test(s, () => expect(p(s), isNull));
    }
  });
}
