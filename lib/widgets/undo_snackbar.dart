import 'package:flutter/material.dart';
import '../language_manager.dart';

/// কিছু মোছার পরে বার্তা দেখায়, পাশে দুটো বাটন:
///  • "ফিরিয়ে আনুন" — মোছাটা বাতিল করে জিনিসটা ফেরত আনে।
///  • "ঠিক আছে" — মোছাটা মেনে নেয়, বার্তা সাথে সাথে চলে যায়।
/// কিছু না চাপলে কয়েক সেকেন্ড পরে বার্তা নিজেই চলে যায় (মোছাটাই থাকে)।
/// মোছার আগেই `ScaffoldMessenger.of(context)` নিয়ে রাখুন, কারণ মোছার পরে
/// কার্ড/উইজেটটা স্ক্রিন থেকে চলে যেতে পারে।
void showUndoSnackBar(
  ScaffoldMessengerState messenger,
  String message,
  Future<void> Function() onUndo, {
  Duration duration = const Duration(seconds: 6),
}) {
  messenger.hideCurrentSnackBar();

  var handled = false; // দুবার চাপলে যেন দুবার ফিরিয়ে না আনে

  Future<void> undo() async {
    if (handled) return;
    handled = true;
    messenger.hideCurrentSnackBar();
    try {
      await onUndo();
      messenger.showSnackBar(
        SnackBar(
          content: Text(trx('Restored ✓', 'ফিরিয়ে আনা হয়েছে ✓')),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      debugPrint('Undo failed: $e');
      messenger.showSnackBar(
        SnackBar(
          content: Text(trx('Could not restore. Please try again.',
              'ফিরিয়ে আনা যায়নি। আবার চেষ্টা করুন।')),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void accept() {
    if (handled) return;
    handled = true;
    messenger.hideCurrentSnackBar();
  }

  messenger.showSnackBar(
    SnackBar(
      duration: duration,
      // action না থাকলেও নিশ্চিত করি যে সময় শেষে বার্তা নিজেই চলে যাবে।
      persist: false,
      behavior: SnackBarBehavior.floating,
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      content: Row(
        children: [
          Expanded(child: Text(message)),
          TextButton(
            onPressed: undo,
            style: TextButton.styleFrom(
              foregroundColor: Colors.amberAccent,
              minimumSize: const Size(48, 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(trx('UNDO', 'ফিরিয়ে আনুন'),
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          TextButton(
            onPressed: accept,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 44),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(trx('OK', 'ঠিক আছে'),
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    ),
  );
}
