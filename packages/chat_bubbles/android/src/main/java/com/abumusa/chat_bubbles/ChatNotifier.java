package com.abumusa.chat_bubbles;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.Rect;
import android.graphics.RectF;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;

import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.app.Person;
import androidx.core.content.LocusIdCompat;
import androidx.core.content.pm.ShortcutInfoCompat;
import androidx.core.content.pm.ShortcutManagerCompat;
import androidx.core.graphics.drawable.IconCompat;

import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Study Chat-এর মেসেজ নোটিফিকেশন (কথোপকথন স্টাইল), বাবল আর চ্যাট হেড দেখানো */
final class ChatNotifier {
    static final String CHANNEL = "study_chat";
    static final int NOTIF_ID = 4242;
    private static final String TAG = "ChatBubbles";

    private static final ExecutorService exec = Executors.newSingleThreadExecutor();
    private static final Map<String, List<Object[]>> history = new HashMap<>();
    private static final Map<String, Bitmap> photoCache = new HashMap<>();

    private ChatNotifier() {}

    static void show(Context ctx, Map<String, Object> a) {
        final Context app = ctx.getApplicationContext();
        exec.execute(() -> {
            try {
                post(app, a);
            } catch (Throwable t) {
                Log.e(TAG, "show failed", t);
            }
        });
    }

    static String s(Map<String, Object> a, String k) {
        Object v = a.get(k);
        return v == null ? "" : v.toString();
    }

    private static void post(Context ctx, Map<String, Object> a) {
        String chatId = s(a, "chatId");
        if (chatId.isEmpty()) return;
        if (chatId.equals(ChatBubblesPlugin.openChatId)) return;

        String chatName = s(a, "chatName");
        String title = s(a, "title");
        if (title.isEmpty()) title = chatName.isEmpty() ? "Study Chat" : chatName;
        String sender = s(a, "sender");
        if (sender.isEmpty()) sender = title;
        String body = s(a, "body");
        String senderId = s(a, "senderId");
        String photoUrl = s(a, "photoUrl");
        String mode = s(a, "mode");
        String me = s(a, "me");
        if (me.isEmpty()) me = "You";
        boolean isGroup = "true".equals(s(a, "isGroup"));

        ensureChannel(ctx);

        Bitmap photo = loadPhoto(photoUrl);
        Bitmap senderSquare = square(photo, sender);
        Bitmap convSquare = isGroup ? square(null, chatName.isEmpty() ? title : chatName) : senderSquare;
        Bitmap convCircle = circle(convSquare);

        Person person = new Person.Builder()
                .setName(sender)
                .setKey(senderId.isEmpty() ? sender : senderId)
                .setIcon(IconCompat.createWithBitmap(circle(senderSquare)))
                .build();

        Intent open = openIntent(ctx, a);
        PendingIntent contentPi = PendingIntent.getActivity(ctx, chatId.hashCode(), open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        // কথোপকথনের শর্টকাট (Android-এ "Conversation" আর বাবলের জন্য দরকার)
        String shortcutId = "chat_" + chatId;
        try {
            ShortcutInfoCompat.Builder sb = new ShortcutInfoCompat.Builder(ctx, shortcutId)
                    .setLongLived(true)
                    .setShortLabel(isGroup ? (chatName.isEmpty() ? title : chatName) : sender)
                    .setIcon(IconCompat.createWithAdaptiveBitmap(adaptive(convSquare)))
                    .setIntent(new Intent(open));
            if (!isGroup) sb.setPerson(person);
            ShortcutManagerCompat.pushDynamicShortcut(ctx, sb.build());
        } catch (Throwable t) {
            Log.w(TAG, "shortcut", t);
        }

        List<Object[]> h;
        synchronized (history) {
            h = history.get(chatId);
            if (h == null) {
                h = new ArrayList<>();
                history.put(chatId, h);
            }
            h.add(new Object[]{person, body, System.currentTimeMillis()});
            while (h.size() > 6) h.remove(0);
            h = new ArrayList<>(h);
        }
        NotificationCompat.MessagingStyle style =
                new NotificationCompat.MessagingStyle(new Person.Builder().setName(me).build());
        if (isGroup) {
            style.setConversationTitle(chatName.isEmpty() ? title : chatName);
            style.setGroupConversation(true);
        }
        for (Object[] m : h) style.addMessage((String) m[1], (Long) m[2], (Person) m[0]);

        NotificationCompat.Builder nb = new NotificationCompat.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_chat)
                .setColor(0xFF4F46E5)
                .setContentTitle(title)
                .setContentText(body)
                .setLargeIcon(convCircle)
                .setStyle(style)
                .setShortcutId(shortcutId)
                .setLocusId(new LocusIdCompat(shortcutId))
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(contentPi)
                .addPerson(person);

        if ("bubbles".equals(mode) && Build.VERSION.SDK_INT >= 30) {
            Intent bi = new Intent(Intent.ACTION_VIEW)
                    .setClassName(ctx.getPackageName(), ctx.getPackageName() + ".ChatBubbleActivity")
                    .setData(Uri.parse("studymate://chat/" + Uri.encode(chatId)));
            putExtras(bi, a);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT
                    | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0);
            PendingIntent bpi = PendingIntent.getActivity(ctx, chatId.hashCode() + 1, bi, flags);
            NotificationCompat.BubbleMetadata bubble = new NotificationCompat.BubbleMetadata.Builder(
                    bpi, IconCompat.createWithAdaptiveBitmap(adaptive(convSquare)))
                    .setDesiredHeight(640)
                    .build();
            nb.setBubbleMetadata(bubble);
        }

        try {
            NotificationManagerCompat.from(ctx).notify(chatId, NOTIF_ID, nb.build());
        } catch (SecurityException e) {
            Log.w(TAG, "no notification permission");
        }

        if ("heads".equals(mode) && (Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(ctx))) {
            final Bitmap headImg = convCircle;
            new Handler(Looper.getMainLooper()).post(() -> ChatHeads.show(ctx, a, headImg));
        }
    }

    // ---------- অ্যাপ লক চালু থাকলে ----------
    // আগের "study_chat_private" চ্যানেলে শব্দ ছিল; চ্যানেলের শব্দ পরে বদলানো যায় না, তাই নতুন নাম
    private static final String PRIVATE_CHANNEL = "study_chat_silent";
    private static final String PRIVATE_TAG = "private";
    private static int privateCount = 0;

    /** কে বা কী লিখেছে তা ছাড়া একটাই নীরব নোটিফিকেশন: শব্দ, ভাইব্রেশন, ভেসে ওঠা কিছুই নেই, শুধু আইকনের কোণে চিহ্ন। */
    static synchronized void showPrivate(Context ctx, Map<String, Object> a) {
        String chatId = s(a, "chatId");
        if (chatId.isEmpty() || chatId.equals(ChatBubblesPlugin.openChatId)) return;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            NotificationChannel ch = new NotificationChannel(PRIVATE_CHANNEL, "Study Chat (App Lock)",
                    NotificationManager.IMPORTANCE_DEFAULT);
            ch.setDescription("New message alert without name or text");
            ch.setLockscreenVisibility(android.app.Notification.VISIBILITY_SECRET);
            ch.setSound(null, null);
            ch.enableVibration(false);
            ch.setShowBadge(true);
            nm.createNotificationChannel(ch);
            nm.deleteNotificationChannel("study_chat_private");
        }
        privateCount++;
        PendingIntent pi = PendingIntent.getActivity(ctx, PRIVATE_TAG.hashCode(), openIntent(ctx, a),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        NotificationCompat.Builder nb = new NotificationCompat.Builder(ctx, PRIVATE_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_chat)
                .setColor(0xFF4F46E5)
                .setContentTitle("StudyMate")
                .setContentText(s(a, "text"))
                .setNumber(privateCount)
                .setVisibility(NotificationCompat.VISIBILITY_SECRET)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setSilent(true)
                .setAutoCancel(true)
                .setContentIntent(pi);
        try {
            NotificationManagerCompat.from(ctx).notify(PRIVATE_TAG, NOTIF_ID, nb.build());
        } catch (SecurityException e) {
            Log.w(TAG, "no notification permission");
        }
    }

    static synchronized void cancelPrivate(Context ctx) {
        privateCount = 0;
        cancel(ctx, PRIVATE_TAG);
    }

    /** লেখাসহ পুরোনো চ্যাট নোটিফিকেশন আর আইকনের শর্টকাট (বন্ধুদের নাম) সরানো */
    static void clearChats(Context ctx) {
        synchronized (history) {
            history.clear();
        }
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            for (android.service.notification.StatusBarNotification n : nm.getActiveNotifications()) {
                if (CHANNEL.equals(n.getNotification().getChannelId())) nm.cancel(n.getTag(), n.getId());
            }
        }
        ShortcutManagerCompat.removeAllDynamicShortcuts(ctx);
    }

    static void cancel(Context ctx, String chatId) {
        try {
            NotificationManagerCompat.from(ctx).cancel(chatId, NOTIF_ID);
        } catch (Throwable ignored) {
        }
    }

    static void clearHistory(String chatId) {
        synchronized (history) {
            history.remove(chatId);
        }
    }

    // ---------- চ্যাট খোলার ইন্টেন্ট ----------
    static Intent openIntent(Context ctx, Map<String, Object> a) {
        // ডেটা (uri) দিই না: তাহলে অ্যাপের আগের টাস্কটাই সামনে আসে, নতুন কপি খোলে না
        Intent i = new Intent(Intent.ACTION_VIEW)
                .setClassName(ctx.getPackageName(), ctx.getPackageName() + ".RootActivity")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        putExtras(i, a);
        return i;
    }

    static void putExtras(Intent i, Map<String, Object> a) {
        i.putExtra("sm_chat_id", s(a, "chatId"));
        i.putExtra("sm_chat_name", s(a, "chatName"));
        i.putExtra("sm_is_group", "true".equals(s(a, "isGroup")));
        i.putExtra("sm_sender_id", s(a, "senderId"));
    }

    static Map<String, Object> extract(Intent i) {
        if (i == null) return null;
        String id = i.getStringExtra("sm_chat_id");
        if (id == null || id.isEmpty()) return null;
        Map<String, Object> m = ChatBubblesPlugin.mapOf(id,
                i.getStringExtra("sm_chat_name"),
                i.getBooleanExtra("sm_is_group", false),
                i.getStringExtra("sm_sender_id"));
        m.put("window", i.getBooleanExtra("sm_window", false));
        // একই ইন্টেন্ট দ্বিতীয়বার (যেমন স্ক্রিন ঘোরালে) যেন আবার চ্যাট না খোলে
        i.removeExtra("sm_chat_id");
        return m;
    }

    private static void ensureChannel(Context ctx) {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm.getNotificationChannel(CHANNEL) == null) {
            NotificationChannel ch = new NotificationChannel(CHANNEL, "Study Chat", NotificationManager.IMPORTANCE_HIGH);
            ch.setDescription("New messages in Study Chat");
            nm.createNotificationChannel(ch);
        }
    }

    // ---------- ছবি ----------
    private static Bitmap loadPhoto(String url) {
        if (url == null || !url.startsWith("https://")) return null;
        synchronized (photoCache) {
            Bitmap c = photoCache.get(url);
            if (c != null) return c;
        }
        HttpURLConnection con = null;
        try {
            con = (HttpURLConnection) new URL(url).openConnection();
            con.setConnectTimeout(4000);
            con.setReadTimeout(4000);
            try (InputStream in = con.getInputStream()) {
                Bitmap b = BitmapFactory.decodeStream(in);
                if (b != null) {
                    synchronized (photoCache) {
                        if (photoCache.size() > 30) photoCache.clear();
                        photoCache.put(url, b);
                    }
                }
                return b;
            }
        } catch (Throwable t) {
            return null;
        } finally {
            if (con != null) con.disconnect();
        }
    }

    /** বর্গাকার ছবি: আসল ছবি (মাঝখান থেকে কাটা) বা রঙিন পটভূমিতে নামের প্রথম অক্ষর */
    static Bitmap square(Bitmap photo, String name) {
        int n = 192;
        Bitmap out = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        if (photo != null) {
            int w = photo.getWidth(), h = photo.getHeight(), side = Math.min(w, h);
            Rect src = new Rect((w - side) / 2, (h - side) / 2, (w + side) / 2, (h + side) / 2);
            c.drawBitmap(photo, src, new Rect(0, 0, n, n), new Paint(Paint.FILTER_BITMAP_FLAG));
            return out;
        }
        int[] colors = {0xFF4F46E5, 0xFF0EA5E9, 0xFF10B981, 0xFFF59E0B, 0xFFEF4444, 0xFF8B5CF6, 0xFFEC4899, 0xFF14B8A6};
        String nm = name == null ? "" : name.trim();
        c.drawColor(colors[Math.abs(nm.hashCode()) % colors.length]);
        String letter = nm.isEmpty() ? "S" : new String(Character.toChars(nm.codePointAt(0))).toUpperCase();
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setColor(Color.WHITE);
        p.setTextSize(n * 0.36f);
        p.setFakeBoldText(true);
        p.setTextAlign(Paint.Align.CENTER);
        Paint.FontMetrics fm = p.getFontMetrics();
        c.drawText(letter, n / 2f, n / 2f - (fm.ascent + fm.descent) / 2f, p);
        return out;
    }

    static Bitmap circle(Bitmap sq) {
        int n = sq.getWidth();
        Bitmap out = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        c.drawOval(new RectF(0, 0, n, n), p);
        p.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.SRC_IN));
        c.drawBitmap(sq, 0, 0, p);
        return out;
    }

    /** adaptive আইকন: মাঝের ৬৬% দেখা যায়, তাই চারপাশে একটু বাড়তি জায়গা */
    static Bitmap adaptive(Bitmap sq) {
        int n = 288;
        Bitmap out = Bitmap.createBitmap(n, n, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        int pad = n / 8;
        // কিনারার রং দিয়ে পুরোটা ভরাট, তারপর মাঝখানে ছবি
        c.drawColor(sq.getPixel(1, 1));
        c.drawBitmap(sq, null, new Rect(pad, pad, n - pad, n - pad), new Paint(Paint.FILTER_BITMAP_FLAG));
        return out;
    }
}
