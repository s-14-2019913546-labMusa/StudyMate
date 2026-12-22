package com.abumusa.studymate

import com.abumusa.chat_bubbles.ChatHeads
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode

/**
 * Chat Head চাপলে খোলা ছোট চ্যাট জানালা: পেছনের অ্যাপ/গেম দেখা যায়, StudyMate-এর মূল পর্দা খোলে না।
 * `bubbleMain` চালায়; ওপরের স্বচ্ছ অংশ আর গোল কোনা Dart-এ (main.dart, _BubbleChatApp)।
 */
class ChatWindowActivity : FlutterActivity() {
    override fun getDartEntrypointFunctionName(): String = "bubbleMain"
    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun onStart() {
        super.onStart()
        ChatHeads.windowShown(this)
    }

    override fun onStop() {
        super.onStop()
        ChatHeads.windowHidden(this)
    }
}
