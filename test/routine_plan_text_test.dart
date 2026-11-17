import 'package:flutter_test/flutter_test.dart';
import 'package:studymate/bot_commands.dart';
import 'package:studymate/quick_add_task.dart';
import 'package:studymate/routine_intent.dart';

void main() {
  test('plan without a number: "কালকে সকালে ইংরেজি পড়ব"', () {
    final i = RoutineIntentParser.parse('কালকে সকালে ইংরেজি পড়ব')!;
    expect(i.type, RoutineIntentType.add);
    expect(i.query, 'ইংরেজি');
    final p = QuickTaskParser.parse(i.raw, now: DateTime(2026, 11, 18, 20));
    expect(p.start, DateTime(2026, 11, 19, 8, 0));
    expect(p.timeFound, isTrue);
  });

  test('Banglish plan', () {
    final i = RoutineIntentParser.parse(BotCommandParser.banglish('kal k sokal 7tay englush porbo'))!;
    expect(i.type, RoutineIntentType.add);
    expect(i.query, 'englush');
  });

  test('"মিনিটের জন্য" leaves no broken letters in the subject', () {
    final p = QuickTaskParser.parse('গণিত ৩০ মিনিটের জন্য');
    expect(p.subject, 'গণিত');
    expect(p.minutes, 30);
  });

  test('never makes a task called "ের জন্য এলার্ম…"', () {
    expect(RoutineIntentParser.parse('2 মিনিটের জন্য এলার্ম সেট করো এখন'), isNull);
  });
}
