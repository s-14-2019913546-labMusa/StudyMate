package com.abumusa.studymate

import io.flutter.embedding.android.FlutterActivity

/**
 * Android Bubbles-এর ভেতরের ছোট জানালা। আলাদা Flutter ইঞ্জিনে `bubbleMain` চালায়,
 * যেটা শুধু একটা চ্যাট দেখায়। কোন চ্যাট — তা chat_bubbles প্লাগইন ইন্টেন্ট থেকে দেয়।
 */
class ChatBubbleActivity : FlutterActivity() {
    override fun getDartEntrypointFunctionName(): String = "bubbleMain"
}
