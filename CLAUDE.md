# StudyMate — project notes for Claude Code

## About the owner
- Owner: Abu Musa (GitHub: s-14-2019913546-labMusa). Reply in **Bangla (বাংলা)**, plain and practical.
- He built the app himself (previously with Antigravity) and wants it smoother and more user-friendly.
- Test device: **MEIZU Lucky 08 (Android 14)** connected by USB. Usual workflow: make changes → `flutter run` on the phone → he checks it on the phone.
- Package name: `com.abumusa.studymate`. Firebase project backs auth, Firestore, Storage, FCM.

## How to work here
1. After code changes, run on the phone: `flutter devices` → `flutter run -d <MEIZU id>` (or `flutter build apk --release` for an APK).
2. Bump `version:` in `pubspec.yaml` for every APK he will share — the in-app update popup (`lib/update_service.dart`) compares versions.
3. Commit to a feature branch, not `main`, unless he says otherwise. End commit messages with the attribution lines Claude Code normally adds.
4. Bengali text: keep files UTF-8. A build installed in Nov 2026 showed garbled Bengali (mojibake) on the Tools page ("Next-day Routine (...)") even though GitHub's source is clean — his local copy may have had encoding damage. Never re-save files in another encoding.

## App map (where things live)
- Entry: `lib/main.dart` → `splash_screen.dart` (monthly password check, app lock) → login → `app_entry.dart` decides: onboarding (new accounts only) → `focus_mode_screen.dart` (auto/manual/off) → `dashboard_screen.dart`.
- Bottom tabs: Home (`dashboard_screen.dart`), Tools (`tools_screen.dart`, ~600 lines; tool screens live in `lib/tools/*.dart`), Profile (`profile_screen.dart`).
- Strings: use `'Key'.tr()` with entries in `language_manager.dart`, or `trx('English', 'বাংলা')` for new text. Don't import `easy_localization` in a file that also imports `language_manager.dart` (both define `.tr()` → compile error).
- Checking errors: `flutter analyze` prints `error - ...` (not `error •`). Don't run two flutter commands at once (engine.realm lock crash).
- Tools: AI Study Planner, Next-day/Weekly routine, Calculator, Pomodoro (forest), Stopwatch, Notes (QuickNotes + NoteDetail), PDF Reader, Daily Diary, 1-4-7 Revision, Flashcards, Task History, Daily News, Dictionary, Study Map, Countdown, Calendar, My Study Sheets (Google Sheets → routine), Islamic Life, Breathing, Focus Music, Social Hub (chat, leaderboard, friends, groups), Study Room, Partner Tasks, Web Study, Study Analytics, Notifications, Mood, Sleep, Theme.
- StudyMate Bot (offline, slash commands): `bot_chat_screen.dart`.
- AI: `ai_service.dart` (Gemini via `google_generative_ai`; key stored in `users/{uid}.geminiApiKey`).
- XP/levels/badges/streak: `gamification_service.dart`.
- Backup: `cloud_sync_service.dart`. Google Sheet import: `google_sheet_routine_service.dart`, `multi_sheet_manager_screen.dart`.

## Done on branch `fix/audit-issues-nov2026` (12 Nov 2026, from a full audit)
- Leaderboard read `xp` but XP is saved as `totalXP`; streak was never saved; weekly XP never written → everyone showed 0. Fixed (streak saved via `GamificationService.saveStreak`, weekly XP with Saturday week start).
- Gemini models `gemini-1.5-flash` / `gemini-pro` are shut down → AI always silently fell back to offline. Now tries `gemini-flash-latest`, `gemini-3.5-flash`, `gemini-3.1-flash-lite`, `gemini-2.5-flash`. Added Profile → "AI Settings (Gemini API Key)" with a Test button.
- Notes "Generate AI Quiz" was fake (just a snackbar) → now builds a flashcard deck from the note (offline fallback) and opens it.
- Notes "Version History" was fake (hard-coded times, "(Simulation)") → real versions in `notes/{id}/versions` (last 10), Restore works.
- Focus Music labels didn't match (all were SoundHelix demo songs) → bundled looping offline sounds in `assets/audio/focus_*.ogg` (lo-fi, rain, forest, brown noise).
- Google Sheet re-sync duplicated tasks; Replace mode deleted manual tasks → dedupe by title+topic+start time; Replace only removes `gsheet_` tasks. Bot `/revision` de-duplicated.
- Pomodoro tree died when the screen auto-locked → screen kept on during Focus via MethodChannel `studymate/screen` in `MainActivity.kt`.
- Backup missed many collections and broke above 500 docs → more collections + sub-collections, chunked batches.
- About Us showed hard-coded 1.0.0 → reads `package_info_plus`. Version bumped to `1.0.6+7`.
- Dictionary pronunciation now uses `flutter_tts`. Release signing uses `android/key.properties` if present, else debug key.
- Compiled and run on the MEIZU on 12 Nov 2026. Merged `main` (tools split + UTF-8 fixes) into this branch; the audit fixes were re-applied to `lib/tools/quick_notes_screen.dart` and `pomodoro_timer_screen.dart`.

## UX batch (12 Nov 2026, version 1.0.7+8)
- Tools page: search, "Recently used" row, long-press a tool to pin ⭐ (SharedPreferences `tools_pinned_v1`/`tools_recent_v1`). Calendar and Notifications removed from Tools (Home has them).
- Focus Mode: auto-continues after 3 s; Profile → "Focus screen at startup" (auto/manual/off).
- Undo snackbar after deleting today's task, weekly task, note, flashcard deck (`widgets/undo_snackbar.dart`).
- Quick add: long-press "New Task" → one line, parsed by `quick_add_task.dart` (tests in `test/quick_task_parser_test.dart`). Home empty state has Quick add / Weekly routine buttons.
- Notifications: task start has ▶ Start, end warning has ✓ Complete (`task_notification_actions.dart`, needs `ActionBroadcastReceiver` in the manifest). Completing from a notification does not award XP yet.
- Nightly summary (`nightly_summary_service.dart`, default 21:30, Profile → Nightly summary). Rescheduled with current numbers whenever today's tasks change; "Plan tomorrow" opens the next-day routine form.
- Home-screen widget (`home_widget` package): `StudyWidgetProvider.kt`, `res/layout/study_widget.xml`, data from `home_widget_service.dart` (next task, streak, progress, next prayer from the prayer cache file).
- Onboarding (`onboarding_screen.dart`, `exam_presets.dart`): shown after sign-up only; Profile → "App intro & exam syllabus" for existing users. BCS/Bank/Primary presets add a Study Map folder + optional Sat–Thu routine.
- Profile → "Text size & font": in-app text scale, Hind Siliguri / Noto Sans Bengali, Bengali font as main font in Bengali.
- Guided empty states (`widgets/empty_state.dart`) for Flashcards, Study Map, Countdown; skeleton loaders (`widgets/skeleton.dart`) on Home, Notes, Weekly, Task History, Flashcards, Study Map, Countdown.
- Task card buttons 46dp tall, header icons have bigger tap areas.
- ~170 snackbar/error messages now follow the chosen language.
- Firestore offline persistence was already on (`main.dart`); task cards now share one cached folder list instead of one read per card.

## Project cleanup (13 Nov 2026)
- Removed from repo: `scripts/` (old one-off scripts + raw docx), `linux/`, `macos/`, `windows/`, stray `git` file, unused `joishtho_*.png`. **`ios/` kept on purpose** — he wants an iPhone version later (needs an iOS app in Firebase + `flutterfire configure`, and a Mac to build).
- PC: old outer `StudyMate App/.git`, unused `StudyMate App/Android SDK`, empty files and logs went to the Recycle Bin. Real Android SDK: `C:\Users\MSI\AppData\Local\Android\Sdk`; Flutter SDK: `E:\development\Appss\flutter`.
- Built APKs go to `E:\development\StudyMate App\releases\` (outside git). README.md describes layout, release steps, git workflow.

## Routine bot (13 Nov 2026, v1.0.10+11, branch `feature/routine-bot`)
- Owner: the app is mainly a ROUTINE app; quiz is low priority (quiz chip moved last, bolt icon → "what now").
- `routine_intent.dart` (pure, tested in `test/routine_intent_test.dart`): understands এখন কী পড়ব / কাল ৭টায় গণিত ২ ঘণ্টা / ইংরেজিটা ৯টায় সরাও / গণিত ২০ মিনিট পিছাও / ফিজিক্স কালকে দাও / রসায়ন বাদ দাও / বাকিগুলো কালকে / কালকের প্ল্যান. Task lookup with Bengali↔English subject synonyms; current/next/missed/overlap helpers.
- `routine_assistant.dart`: reads/writes `dailyRoutines/{yyyy-MM-dd}.tasks`, reschedules notifications, copies weekly routine (`[WR]`, sets `weekly_imported_<date>`), start/complete reuse `TaskNotificationActions.handle`.
- `bot_routine.dart` is a `part of bot_chat_screen.dart` (extension on the state). Bot messages can carry buttons (`actions` [{label,type,data}], hidden after one tap); undo for delete/move/add.
- Check-in notification: id `task.id.hashCode + 2`, 10 min after start (alarm-enabled tasks), buttons ▶ Start (background) / +15 min / Tomorrow (open app → `BotChatScreen(initialAction: 'task_postpone15|payload')`). Cancelled when the task is started/completed (dashboard `_updateTaskInFirestore`, notification Start/Complete).
- Nightly summary body tap → `open:bot_plan` → bot "কালকের প্ল্যান".
- Not yet tried on the phone by the owner.

## 17 Nov 2026 (branch `feature/routine-bot`, not yet tried on the phone)
- Undo snackbar (`widgets/undo_snackbar.dart`): Undo + OK buttons, closes after 6 s. Flutter here sets `SnackBar.persist = action != null`, so any SnackBar with an action stays forever unless `persist: false`.
- Forum: each question is "সবাই" or "শুধু ফ্রেন্ড" (`visibility`, `allowedUids` = author + accepted friends at post time). List merges public / allowedUids-contains-me / my own queries (orderBy createdAt, falls back to unordered if index missing).
- `docs/firestore.rules` is the full live rule set (published by Claude in the console on 17 Nov; includes friend-request fix and forum visibility). The correct Google account is signed in at `/u/1/` in the built-in browser.
- Composite indexes created in the console on 17 Nov: forum_posts (visibility/allowedUids/authorId + createdAt desc) and users (weeklyXpWeek asc + weeklyXp desc). Firebase project owner account is "Abu Musa" (shows at `/u/1/` in the built-in browser; sign-ins there can expire).
- Phone test on 17 Nov: no crash, no PERMISSION_DENIED in the log.
- Sheet viewer (`sheet_viewer_screen.dart`, opened from My Study Sheets): tabs at the bottom, "শিটের মতো" (webview_flutter, htmlview) and table view. Editing: `sheets_edit_service.dart` (Google Sheets API, scope `spreadsheets`, enabled in Cloud console 17 Nov). Writes only changed cells (keeps formulas), append row, delete row. Sensitive scope, app unverified → "Google hasn't verified this app" screen and 100-user lifetime cap (2 used on 17 Nov).
- Bot study log + sheet commands (18 Nov): `study_log.dart` (pure parser, tests `test/study_log_test.dart`), `study_log_service.dart` (StudyLogService: app routine via `RoutineAssistant.logStudy`, Firestore `users/{uid}/study_log`, Google Sheet tab "পড়ার লগ"; SheetRoutineBridge: import routine rows by date, find+update a row in a routine sheet (date col) or syllabus tracker (status/time/done-date/% cols), undo with old values; tests `test/sheet_bridge_test.dart` with a sample of the owner's BCS sheet). Bot part file `bot_study_log.dart`; order in `_processMessage`: study log → sheet command → routine intent. Log sheet choice in SharedPreferences `study_log_sheet_url` ('none' = app only). Owner's BCS sheet is a syllabus tracker (per-subject tabs: টপিক, প্রস্তুতি %, পড়ার সময় (ঘণ্টা), বর্তমান স্ট্যাটাস, সম্পন্ন করার তারিখ), not a date routine.
- Bot controls the app (18 Nov, owner chose sections 1,3,8,9,10,11,12 only — NOT goals/streak, Pomodoro/stopwatch/music, notes/diary/mood, flashcard/MCQ, Study Map/countdown): parser `bot_commands.dart` (tests `test/bot_commands_test.dart`, incl. "leaves other commands alone"), handlers `bot_app_control.dart` (part of bot_chat_screen). Order in `_processMessage`: app command → study log → sheet command → routine intent. Reminders: `reminder_service.dart` (ids 880000+, prefs `bot_reminders_v1`). Sheet mode pref `bot_sheet_mode` off/log/full; with no linked sheet the bot never mentions sheets; asks once which log sheet (`study_log_sheet_asked`); asks before adding a status column (`NeedStatusColumn`). Help text shows sheet lines only when sheets are active.
- Fixed: sleep scheduling used `cancelAllNotifications()` (wiped task/prayer/summary reminders) → `cancelSleepNotifications()` (ids 1–5); bedtime "+30m" now keeps the morning alarm.
- Overflow check (18 Nov night): toured every screen + ~50 second-level screens/dialogs on the phone in English, Bengali, and Bengali at 130% text; logcat showed 0 "RenderFlex overflowed". Tour scripts used adb + `uiautomator dump` to tap by label (labels are exposed through Flutter semantics). If the owner sees yellow/black stripes again, ask for the screen + a screenshot.
- Bot fixes from the owner's real chat: "2 মিনিটের জন্য এলার্ম সেট করো" made a broken task "ের জন্য…" and a later message set the morning wake time to 01:00 (restored to 06:00 on the phone). Now: N-minute alarm/timer = one-time alarm (ReminderService, value 'alarm'); a clock-time alarm changes the wake time only with সকাল/ওঠা/wake or a 3–10 AM time without রাত; quick-add eats "মিনিটের জন্য"; tasks with a dangling vowel sign or alarm/remind words are refused; "সকালে/রাতে" without a number → 8:00/21:00 etc.; plans like "কালকে সকালে ইংরেজি পড়ব" add a task; Banglish (`BotCommandParser.banglish`) and phonetic-keyboard "টেক্সট" understood; bot markdown uses softLineBreak.
- Sleep alarm Snooze used to overwrite `morning_time` permanently → now `alarm_snooze_until`.
- 18 Nov afternoon — overflow check v2: logcat is NOT reliable on this phone (Android drops app log lines), so the first "0 overflows" was wrong. Detector now looks for pure-yellow (#FFFF00) pixels with ≥35% near-black next to them in raw `adb exec-out screencap` (numpy), after every scroll; emoji (⭐👑😊) are ignored. Found and fixed: Stopwatch → Countdown alarm card, 1-4-7 Revision date row. English + Bengali tours otherwise clean. Social Hub tabs now scrollable + translated.
- Study Chat (18 Nov): `lib/study_chat/` (chat_core: send/receipts/typing; chat_widgets: swipe-to-reply, link preview, voice player, stickers, polls; chat_pages: forward, in-chat search, media/files/voice/links, report). Chat doc fields: `typing.{uid}`, `lastRead.{uid}`, `lastDelivered.{uid}`, `lastSenderId`, `archivedBy.{uid}` (Timestamp; returns on newer message), `notifMutedBy.{uid}`; message types text/image/file/audio/sticker/poll, `forwarded`, poll `votes.{uid}`. Reports → `reports` collection (rule published 18 Nov). Push: Cloud Function `notifyStudyChat` (functions/, Node 22, asia-southeast1 = Firestore region, maxInstances 3), deployed 18 Nov with `npx firebase-tools@13.29.1 deploy --only functions` (CLI logged in as the owner account); Artifact Registry cleanup policy 1 day set. Android channel `study_chat`; tapping a push opens the chat (`FcmService._openFromMessage`). GIFs not added (needs a Tenor key).
- Chat bubbles (18 Nov, not yet tried on the phone): Profile → "Chat bubbles" = off / Android Bubbles / Chat Heads (pref `chat_bubble_mode`, also `users/{uid}.chatBubbleMode`). Local plugin `packages/chat_bubbles` (Java): `ChatNotifier` posts our own MessagingStyle notification + conversation shortcut + BubbleMetadata (bubbles mode, Android 11+); `ChatHeads` = WindowManager overlay (SYSTEM_ALERT_WINDOW; drag, snap to edge, drop on ✕, tap opens chat). Bubble window = `ChatBubbleActivity.kt` running Dart entrypoint `bubbleMain` (main.dart). Cloud Function sends data-only (`dataOnly:'true'`, title/body/sender/photoUrl) to bubble/heads users; `_firebaseMessagingBackgroundHandler` → `ChatBubbleMode.showFromData`. Taps open MainActivity with extras `sm_chat_*` → `ChatBubbles.launchChat` / `openChat` → `FcmService.openChat`. Function redeployed 18 Nov.
- 22 Dec 2026: App Lock reworked. `LockGate` (main.dart, in `MaterialApp.builder`) covers the whole app when `AppLockService().isLocked` (before, Back or a tapped notification got past the lock). App PIN + fingerprint/face, optionally the phone's own pattern/PIN; relock at once / 1 / 5 min; 5 wrong PINs = 30 s wait; Recents preview hidden (Android 13+). `FcmService.openChat` waits via `whenUnlocked`.
- With App Lock on, chat messages show no name/text: `ChatNotifier.showPrivate` (channel `study_chat_private`, sound + badge, no heads-up, hidden on the lock screen), no bubbles/heads. `users/{uid}.chatBubbleMode` is sent as 'heads' even if the user chose off, so the Cloud Function sends data-only pushes. Lock on/off with real messages not yet tried on the phone.
- 22 Dec 2026: sheet parser rejects banner/syllabus pages (gave 30 blank tasks) and accepts both encodings of য়; daily goal has one source (`StudyHabitsService.getDailyGoal`); status bar icons follow the theme (`ThemeManager.statusBarFor`, coloured AppBars set it themselves). `test/widget_test.dart` always hangs: run the other tests by file.
- 22 Dec 2026: "random" chat notifications on the MEIZU = the phone freezes StudyMate 10–40 s after leaving it; pushes that arrive while frozen are lost (logcat events: `am_freeze`, then GCM `result=CANCELLED`). Added battery-optimisation exemption request (`study_chat/background_access.dart`, asked once in the chat list; also Profile → Chat bubbles). Whether the exemption stops the freezing is not confirmed yet. `notification_alert: [key,buzz,beep,blink]` in `logcat -b events` shows if a sound was played (vibrate mode = 1,0,0). Locked display checked on the phone: sound, red dot, no heads-up.
- 22 Dec 2026 (evening): Chat Head tap opens only a small chat window (`ChatWindowActivity.kt`, transparent, own task, `bubbleMain` with `window: true` → `_panel` in main.dart); tap again = closes and the head docks half-hidden at the edge; it also docks after 4 s. Bubbles never open the main app.
- App Lock on: chat is silent (channel `study_chat_silent`), only the red mark on the icon. Task reminders and alarms still ring.
- Hide the app (Profile → Security → অ্যাপ লুকান, needs App Lock): the icon becomes "Calculator" (activity-alias `.CalculatorIcon`; the normal icon is the alias `.MainActivity`, the real activity is `RootActivity`). Opens as a working calculator (`calculator_disguise.dart`); PIN then = opens StudyMate, long-press = shows the normal lock screen. While hidden: no notifications/alarms/widget (receivers disabled in `AppHide.kt`); missed reminders are dropped on return, the rest rescheduled. The icon changes when leaving the app (onStop), because disabling the current alias closes its activity. Removing the icon completely was tried on the MEIZU: Android shows a StudyMate icon anyway, so the disguise is used on all phones.
- `RootActivity` keeps a MAIN/LAUNCHER filter with a `studymate-dev` scheme only so `flutter run` finds it.
- Lost chat messages on the MEIZU: Flyme freezes the app 15 s after it leaves the screen (`am_freeze`). Fix: Profile → Chat bubbles → "মেসেজ সাথে সাথে আনো" (`KeepAliveService.kt`, foreground service type specialUse, opt-in, pref `chat_keep_alive`; off while the app is hidden; restarts on boot/update/app open). Swiping the app away in Recents still force-stops it on Flyme.
- Recents on the MEIZU: "Clear all" makes the Flyme launcher force-stop every app except its built-in list (Messenger and WhatsApp are on it, StudyMate cannot be) and apps the user locked: Recents → tap the app name above the card → Lock. After a force-stop Android delivers no push until the app is opened. Real messages with the keep-alive switch on arrived on 22 Dec (16:30, 16:34).
- Install on the phone with `adb install -r` (keeps data). `flutter install` uninstalls first and wipes local settings.
- 22 Dec 2026 (17:35): chat rules are live and members-only (`docs/firestore.rules`): 1-1 chat members come from the id `uid1_uid2`, group members from `participants`; only admins add/remove members or rename; `conversations` closed. Test (77 checks, local emulator only): `rules_test/chat_rules.mjs`, command at its top (Java = Android Studio's `jbr`). Publish with `firebase-tools deploy --only firestore:rules`, never a plain `deploy`. Old rules are saved in `releases/rules-backup-2026-12-22/`. Leaving a group now writes the "left" message before leaving (older APKs show an error after leaving, but the leave works).
- 22 Dec 2026 (evening): Storage rules live from `docs/storage.rules` (until then the server had the open default): chat files only for the two members (group files need the exact address), backups and note files owner only, no listing anywhere, sent chat files cannot be replaced or deleted. A new upload folder needs its own rule there. Test: `rules_test/storage_rules.mjs` (86 checks); publish with `deploy --only storage`. Checked with the owner's login on the live server (text, photo, voice, group create/delete, backup, note image; listing or writing others' data is refused). Still open to every signed-in user: `users/{uid}.geminiApiKey`/`fcmToken`, `study_rooms`, `partner_rooms`.

## Open questions / still to do
- Firestore rules: confirm writes are allowed for `users/{uid}` fields `streak`, `weeklyXp`, `weeklyXpWeek` and `users/{uid}/notes/{id}/versions`.

## 13 Nov 2026 (version 1.0.9+10)
- Project IS on Blaze (owner confirmed). Storage rules to paste by hand: `docs/storage-rules.md` (also suggests a $1 budget alert).
- Profile photo: resized to 512px, uploaded to `profile_photos/{uid}.jpg`, https URL saved in `users/{uid}.photoUrl` + Auth (local copy kept; falls back to local path if upload fails). All avatars go through `widgets/avatar_image.dart` → `avatarImageProvider()` (ignores other users' local paths). Chat list now shows friends' photos.
- Completing a task from the notification now awards +10 XP (skipped if already completed).
- Release keystore created: `android/studymate-release.jks` + `android/key.properties` (both git-ignored, alias `studymate`). SHA-1 `9B:B6:04:EA:32:E1:D4:0F:63:F5:A6:6C:56:1F:44:27:62:BD:7F:CB` must be added in Firebase → Project settings → Android app, or Google Sign-In fails in release. He must back up both files; losing them = no more updates over the same install. First release-signed APK needs a one-time uninstall of old (debug-signed) installs.
- ~417 plain `Text('...')` labels in 43 files now use `trx('en','bn')`. Remaining: hintText/labelText/tooltips and strings built with `$`.

## Study features (12 Nov 2026, same branch)
- MCQ practice & model test: `lib/mcq/` (service, test, result, home + import sheet, mistake book). Starter bank `assets/data/mcq_bank.json` (80 Qs, 8 subjects, tagged by exam). Users add Qs by paste (ক/খ/গ/ঘ + "উত্তর: খ") or AI (`AIService.generateMcqs`); stored in `users/{uid}/mcq_questions`. Results in `mcq_results` → weak subjects.
- Mistake Book: `users/{uid}/mistakes`, 1-4-7 schedule, mastered after 3 correct reviews; wrong answers also go to the "ভুল প্রশ্ন (MCQ)" flashcard deck.
- Today's Revision (`daily_review_screen.dart`): due flashcards across all decks (existing per-card SRS) + due mistakes; Home card shows the count. `FlashcardStudyScreen` reads `card['_deckId']` for mixed decks.
- Photo to Note (`photo_to_note_screen.dart`): Gemini vision OCR (`AIService.extractTextFromImage`, needs the user's Gemini key) → note / MCQ / flashcards.
- Study Map pacing: folder field `examDate`; header shows days left, topics/day (keeps ~10% days for revision) and the 3 subjects furthest behind.
- Tests: `test/mcq_test.dart` (bank validity, paste parser).

## Habit & social features (12 Nov 2026, same branch)
- Owner rule: **nothing that costs money**. OCR is on-device Tesseract (`offline_ocr_service.dart`, vendored plugin in `packages/flutter_tesseract_ocr` because the pub version uses `jcenter()`); Bengali/English traineddata downloads once from the official tessdata_fast repo. Gemini stays optional (user's own free key) and every call has a timeout.
- Firestore rules must be updated by hand in the console: see `docs/firestore-rules-additions.md` (mistakes, mcq_*, forum_posts were PERMISSION_DENIED).
- `study_habits_service.dart`: daily goal (+20 XP), study minutes (tasks + Pomodoro trees), streak day-off (2/month, used in `GamificationService.calculateStreak`), 9 PM reminder, distraction count, weekly minutes (`users/{uid}.weeklyStudyMinutes/weeklyStudyWeek`), Friday 8 PM weekly report notification.
- `weekly_report_screen.dart`, `focus_hub_screen.dart` (4th tab "Focus"), `dnd_service.dart` + MethodChannel `studymate/dnd` in `MainActivity.kt`.
- Pomodoro: 10 s grace + warning notification when leaving the app; auto DND option.
- Voice task add: mic in quick add (`speech_to_text`, phone's own recognizer); parser understands কাল/পরশু/tomorrow, Bengali number words, সাড়ে, আধা/দেড়/আড়াই ঘণ্টা; future-day tasks go to that day's routine.
- Phone file backup/restore in Cloud Backup screen (save/share JSON, restore from file).
- Group weekly challenge + leaderboard (`group_challenge_card.dart`, `chats/{id}.weeklyGoalMinutes`), live group Pomodoro in Study Room (`tools/live_room_timer.dart`, `study_rooms/{code}.liveTimer`), Q&A forum (`forum_screen.dart`, `forum_posts`).

## Still open from the UX list
- 4th bottom tab (Chat or Focus) — not added; screens there have their own Scaffold/back button, needs care.
- Language: many plain labels (not snackbars) are still English-only or Bengali-only; continue with `trx()` screen by screen.
- Nightly summary is computed when the app last updated it; if the app is not opened for a day the numbers can be stale.

## PDF → MCQ import (13 Nov 2026, version 1.0.8+9)
- MCQ Practice → "প্রশ্ন যোগ" sheet → "PDF থেকে প্রশ্ন যোগ করুন" opens `lib/mcq/pdf_import_screen.dart` (pick PDF → page range + subject → read → review list → save).
- `pdf_text_service.dart`: pdfrx (PDFium, native assets) text per page; pages with <40 real chars (scanned/CamScanner) are rendered at ~200 dpi grey PNG and read by `OfflineOcrService` (Tesseract). Option "read every page as OCR". No page limit, one page at a time, Stop button keeps what was read.
- `pdf_mcq_parser.dart`: numbered questions (১। / 1. / Q1.), inline options split ("ক) .. খ) .." / "(ক)" / "a." / "গ. ৭ ঘ. ৯"), inline "উত্তর:"/"Ans:" (letter or option text), `*`/✓ marks, ব্যাখ্যা lines, answer-key lines ("১.ক ২.খ", "1-a, 2-c") matched by question number. Falls back to `McqService.parsePasted` if nothing found.
- `bijoy_converter.dart`: SutonnyMJ/Bijoy → Unicode (auto-detected, toggle in review) and fixes visual-order kars (ি/ে/ৈ before the consonant) in Unicode PDFs.
- `McqService.saveCustom` now commits in chunks of 400 (Firestore 500 limit). Saved questions have `source: 'pdf'`.
- Tests: `test/pdf_mcq_parser_test.dart`. Not yet tried on the phone or with a real question-bank PDF (none in the project folder yet).

## Tools order (13 Nov 2026)
- Default order in `_defaultCategories()` (`tools_screen.dart`) is by importance; new last section "MCQ & Revision" (MCQ Practice, Mistake Book, Today's Revision).
- Users rearrange via Tools → "সাজান" (or long-press a tool → "টুল সাজান"): `lib/tools/tool_arrange_screen.dart`, drag tools (also across sections), ↑↓ moves sections, "আগের মতো" resets. Saved in SharedPreferences `tools_layout_v1`; `applyToolLayout` appends new tools to their default section. Empty sections are hidden. Test: `test/tool_layout_test.dart`.

## Pomodoro rules & Focus language (13 Nov 2026)
- `lib/tools/pomodoro_timer_screen.dart` rewritten. Focus is always 25 min when the screen opens; "২৫ মিনিট · বদলান" lets the user pick 30–90 for this visit only, with the "25 min is usually best" advice. XP scales with minutes (8 XP per 25).
- Timer runs off an end timestamp (correct after background). Once a focus session has started, leaving the app >10 s kills the tree even while paused; finishing within the grace still counts. Back button mid-focus asks first; leaving kills the tree. Distractions are counted only when a tree dies from leaving (not on a safe return, not on Reset).
- Long break (15 min) after every 4th focus of the day (`pomodoro_cycles_<date>` in SharedPreferences), dots show progress.
- All text in Pomodoro, Stopwatch, Breathing, Focus Music, Focus tab, Weekly Report follows the app language via `trx()`; `LanguageManager.toBnDigits` for Bengali numbers.

## Chat speed (13 Nov 2026)
- `chat_screen.dart`: messages stream created once in initState with `.limit(30)`, +30 when scrolling to the top; chat doc listened once (`_chatSub`) instead of an outer StreamBuilder that recreated the message stream; unread reset only when unread > 0; sending doesn't wait for the server between writes and uses cached participants.
- `conversations_screen.dart`: StreamZip (waited for both streams → list froze) replaced by a combineLatest-style controller.
- `user_profile_cache.dart`: names/photos fetched in batches of 30 and cached 2 min; used by chat list, Social Hub friends, group details.
- Leaderboard no longer streams the whole `users` collection: All Time = top 100 by `totalXP` + top 50 by `streak`; This Week = `weeklyXpWeek == week` ordered by `weeklyXp` (needs composite index, see `docs/firestore-index-leaderboard.md`; falls back without it); Friends = whereIn chunks. One-time load with pull-to-refresh.
- Chat images/avatars use `cached_network_image`.
