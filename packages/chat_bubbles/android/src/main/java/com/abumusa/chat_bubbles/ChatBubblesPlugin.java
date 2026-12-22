package com.abumusa.chat_bubbles;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;

import androidx.annotation.NonNull;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/**
 * Study Chat-এর ভাসমান চ্যাট।
 * - "bubbles": Android 11+ এর নিজস্ব Bubbles (নোটিফিকেশন থেকে বাবল)
 * - "heads": অন্য অ্যাপের উপরে ভেসে থাকা গোল ছবি (Chat Head), "Display over other apps" অনুমতি লাগে
 * একই প্রসেসের সব Flutter ইঞ্জিন (মূল অ্যাপ, বাবল, ব্যাকগ্রাউন্ড FCM) এই প্লাগইন পায়।
 */
public class ChatBubblesPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler,
        ActivityAware, PluginRegistry.NewIntentListener {

    /** এই মুহূর্তে যে চ্যাট খোলা (সেটার জন্য নোটিফিকেশন/হেড দেখানো হবে না) — পুরো প্রসেসে একটাই */
    static volatile String openChatId;

    private MethodChannel channel;
    private Context ctx;
    private Activity activity;
    private ActivityPluginBinding binding;
    private Map<String, Object> pending;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
        ctx = b.getApplicationContext();
        channel = new MethodChannel(b.getBinaryMessenger(), "studymate/chat_bubbles");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding b) {
        if (channel != null) channel.setMethodCallHandler(null);
        channel = null;
    }

    // ---------- Activity (চ্যাট খোলার ইন্টেন্ট) ----------
    @Override
    public void onAttachedToActivity(@NonNull ActivityPluginBinding b) {
        binding = b;
        activity = b.getActivity();
        Map<String, Object> m = ChatNotifier.extract(activity.getIntent());
        if (m != null) pending = m;
        b.addOnNewIntentListener(this);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override
    public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding b) {
        binding = b;
        activity = b.getActivity();
        b.addOnNewIntentListener(this);
    }

    @Override
    public void onDetachedFromActivity() {
        if (binding != null) binding.removeOnNewIntentListener(this);
        binding = null;
        activity = null;
    }

    @Override
    public boolean onNewIntent(@NonNull Intent intent) {
        Map<String, Object> m = ChatNotifier.extract(intent);
        if (m != null && channel != null) channel.invokeMethod("openChat", m);
        return false;
    }

    // ---------- Dart থেকে ডাক ----------
    @Override
    @SuppressWarnings("unchecked")
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "show": {
                    Object a = call.arguments;
                    if (a instanceof Map) ChatNotifier.show(ctx, (Map<String, Object>) a);
                    result.success(null);
                    break;
                }
                case "showPrivate": {
                    Object a = call.arguments;
                    if (a instanceof Map) ChatNotifier.showPrivate(ctx, (Map<String, Object>) a);
                    result.success(null);
                    break;
                }
                case "cancelPrivate":
                    ChatNotifier.cancelPrivate(ctx);
                    result.success(null);
                    break;
                case "clearChats":
                    ChatNotifier.clearChats(ctx);
                    result.success(null);
                    break;
                case "getLaunchChat":
                    result.success(pending);
                    pending = null;
                    break;
                case "setOpenChat": {
                    String id = call.argument("chatId");
                    Boolean cancel = call.argument("cancel");
                    openChatId = id;
                    if (id != null) {
                        ChatNotifier.clearHistory(id);
                        if (cancel == null || cancel) ChatNotifier.cancel(ctx, id);
                        new Handler(Looper.getMainLooper()).post(() -> ChatHeads.removeFor(id));
                    }
                    result.success(null);
                    break;
                }
                case "hideHeads":
                    new Handler(Looper.getMainLooper()).post(ChatHeads::removeAll);
                    result.success(null);
                    break;
                case "backgroundAllowed": {
                    PowerManager pm = (PowerManager) ctx.getSystemService(Context.POWER_SERVICE);
                    result.success(Build.VERSION.SDK_INT < 23
                            || pm.isIgnoringBatteryOptimizations(ctx.getPackageName()));
                    break;
                }
                case "requestBackground":
                    start(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                            Uri.parse("package:" + ctx.getPackageName())));
                    result.success(null);
                    break;
                case "canDrawOverlays":
                    result.success(Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(ctx));
                    break;
                case "requestOverlay": {
                    Intent i = new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:" + ctx.getPackageName()));
                    start(i);
                    result.success(null);
                    break;
                }
                case "bubblesSupported":
                    result.success(Build.VERSION.SDK_INT >= 30);
                    break;
                case "bubblesAllowed": {
                    NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
                    boolean ok;
                    if (Build.VERSION.SDK_INT >= 31) {
                        ok = nm.getBubblePreference() != NotificationManager.BUBBLE_PREFERENCE_NONE;
                    } else if (Build.VERSION.SDK_INT >= 30) {
                        ok = nm.areBubblesAllowed();
                    } else {
                        ok = false;
                    }
                    result.success(ok);
                    break;
                }
                case "openBubbleSettings": {
                    Intent i;
                    if (Build.VERSION.SDK_INT >= 29) {
                        i = new Intent(Settings.ACTION_APP_NOTIFICATION_BUBBLE_SETTINGS);
                        i.putExtra(Settings.EXTRA_APP_PACKAGE, ctx.getPackageName());
                    } else {
                        i = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:" + ctx.getPackageName()));
                    }
                    start(i);
                    result.success(null);
                    break;
                }
                default:
                    result.notImplemented();
            }
        } catch (Throwable t) {
            result.error("chat_bubbles", String.valueOf(t.getMessage()), null);
        }
    }

    private void start(Intent i) {
        if (activity != null) {
            activity.startActivity(i);
        } else {
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(i);
        }
    }

    static Map<String, Object> mapOf(String chatId, String chatName, boolean isGroup, String senderId) {
        Map<String, Object> m = new HashMap<>();
        m.put("chatId", chatId);
        m.put("chatName", chatName);
        m.put("isGroup", isGroup);
        m.put("senderId", senderId);
        return m;
    }
}
