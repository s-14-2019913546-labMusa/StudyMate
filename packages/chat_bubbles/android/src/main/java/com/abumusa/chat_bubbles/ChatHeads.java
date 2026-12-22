package com.abumusa.chat_bubbles;

import android.animation.ValueAnimator;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.DisplayMetrics;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.TextView;

import java.util.Map;

/**
 * মেসেঞ্জারের মতো Chat Head: অন্য অ্যাপের উপরে গোল ছবি।
 * চাপলে শুধু ছোট চ্যাট জানালা খোলে (পুরো অ্যাপ নয়), আবার চাপলে জানালা বন্ধ হয়ে হেড কিনারায় আধা-লুকানো থাকে।
 * টেনে নিচের ✕-এ ফেললে বন্ধ।
 * সব কাজ মূল (UI) থ্রেডে।
 */
public final class ChatHeads {
    private static final String TAG = "ChatHeads";

    private static Context app;
    private static WindowManager wm;
    private static FrameLayout head;
    private static ImageView img;
    private static TextView badge;
    private static WindowManager.LayoutParams lp;
    private static View closeView;
    private static int count = 0;
    private static String currentChat;
    private static Map<String, Object> current;

    /** ছোট চ্যাট জানালা (চোখের সামনে থাকলে; না থাকলে null) আর তাতে কোন চ্যাট */
    private static Activity window;
    private static String windowChat;
    private static boolean leftSide = false;
    private static final Handler ui = new Handler(Looper.getMainLooper());
    private static final Runnable autoDock = () -> { if (window == null) dock(); };
    private static final long DOCK_AFTER = 4000;

    private ChatHeads() {}

    private static int dp(float v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v,
                app.getResources().getDisplayMetrics());
    }

    private static int overlayType() {
        return Build.VERSION.SDK_INT >= 26
                ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                : WindowManager.LayoutParams.TYPE_PHONE;
    }

    static void show(Context ctx, Map<String, Object> a, Bitmap circle) {
        app = ctx.getApplicationContext();
        if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(app)) return;
        try {
            wm = (WindowManager) app.getSystemService(Context.WINDOW_SERVICE);
            if (head == null) build();
            img.setImageBitmap(circle);
            count++;
            currentChat = ChatNotifier.s(a, "chatId");
            current = a;
            badge.setText(count > 9 ? "9+" : String.valueOf(count));
            badge.setVisibility(View.VISIBLE);
            if (window == null) toEdge();
            head.animate().scaleX(1.12f).scaleY(1.12f).setDuration(120)
                    .withEndAction(() -> { if (head != null) head.animate().scaleX(1f).scaleY(1f).setDuration(120); });
        } catch (Throwable t) {
            Log.e(TAG, "show", t);
            head = null;
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private static void build() {
        int size = dp(64);
        head = new FrameLayout(app) {
            @Override
            protected void onConfigurationChanged(Configuration c) {
                super.onConfigurationChanged(c);
                // ফোন আড়াআড়ি হলে (যেমন গেম) নতুন মাপের কিনারায়
                ui.post(() -> { if (head != null) { if (window != null) besideWindow(); else dock(); } });
            }
        };

        img = new ImageView(app);
        FrameLayout.LayoutParams ip = new FrameLayout.LayoutParams(dp(56), dp(56), Gravity.CENTER);
        img.setLayoutParams(ip);
        if (Build.VERSION.SDK_INT >= 21) img.setElevation(dp(4));
        GradientDrawable ring = new GradientDrawable();
        ring.setShape(GradientDrawable.OVAL);
        ring.setColor(Color.WHITE);
        img.setBackground(ring);
        img.setPadding(dp(2), dp(2), dp(2), dp(2));
        head.addView(img);

        badge = new TextView(app);
        GradientDrawable red = new GradientDrawable();
        red.setShape(GradientDrawable.OVAL);
        red.setColor(0xFFEF4444);
        red.setStroke(dp(2), Color.WHITE);
        badge.setBackground(red);
        badge.setTextColor(Color.WHITE);
        badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        badge.setGravity(Gravity.CENTER);
        badge.setIncludeFontPadding(false);
        if (Build.VERSION.SDK_INT >= 21) badge.setElevation(dp(6));
        FrameLayout.LayoutParams bp = new FrameLayout.LayoutParams(dp(22), dp(22), Gravity.TOP | Gravity.END);
        badge.setLayoutParams(bp);
        head.addView(badge);

        DisplayMetrics dm = app.getResources().getDisplayMetrics();
        lp = new WindowManager.LayoutParams(size, size, overlayType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT);
        lp.gravity = Gravity.TOP | Gravity.START;
        leftSide = false;
        lp.x = dm.widthPixels - size;
        lp.y = dm.heightPixels / 4;

        head.setOnTouchListener(new View.OnTouchListener() {
            float sx, sy;
            int ox, oy;
            boolean drag;

            @Override
            public boolean onTouch(View v, MotionEvent e) {
                switch (e.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        sx = e.getRawX();
                        sy = e.getRawY();
                        ox = lp.x;
                        oy = lp.y;
                        drag = false;
                        ui.removeCallbacks(autoDock);
                        head.setAlpha(1f);
                        return true;
                    case MotionEvent.ACTION_MOVE: {
                        float dx = e.getRawX() - sx, dy = e.getRawY() - sy;
                        if (!drag && Math.hypot(dx, dy) > dp(8)) {
                            drag = true;
                            showClose();
                        }
                        if (drag) {
                            lp.x = ox + (int) dx;
                            lp.y = oy + (int) dy;
                            update();
                            highlightClose(nearClose());
                        }
                        return true;
                    }
                    case MotionEvent.ACTION_UP:
                    case MotionEvent.ACTION_CANCEL:
                        if (!drag) {
                            // চেপে ধরে রেখে ছেড়ে দেওয়া মানে খোলা নয়
                            boolean tap = e.getActionMasked() == MotionEvent.ACTION_UP
                                    && e.getEventTime() - e.getDownTime() < 500;
                            if (tap) toggle();
                            else if (window == null) toEdge();
                        } else {
                            boolean close = nearClose();
                            hideClose();
                            if (close) removeAll();
                            else if (window != null) besideWindow();
                            else toEdge();
                        }
                        return true;
                }
                return false;
            }
        });
        wm.addView(head, lp);
    }

    private static void update() {
        try {
            if (head != null) wm.updateViewLayout(head, lp);
        } catch (Throwable ignored) {
        }
    }

    private static boolean nearClose() {
        DisplayMetrics dm = app.getResources().getDisplayMetrics();
        float cx = lp.x + dp(32), cy = lp.y + dp(32);
        float tx = dm.widthPixels / 2f, ty = dm.heightPixels - dp(110);
        return Math.hypot(cx - tx, cy - ty) < dp(110);
    }

    private static void toEdge() {
        if (head == null) return;
        DisplayMetrics dm = app.getResources().getDisplayMetrics();
        int size = dp(64);
        leftSide = lp.x + size / 2 < dm.widthPixels / 2;
        moveTo(leftSide ? 0 : dm.widthPixels - size, lp.y);
        head.setAlpha(1f);
        ui.removeCallbacks(autoDock);
        ui.postDelayed(autoDock, DOCK_AFTER);
    }

    /** কিনারায় আধা-লুকানো: গেম বা অন্য অ্যাপে বাধা দেয় না */
    private static void dock() {
        if (head == null) return;
        ui.removeCallbacks(autoDock);
        DisplayMetrics dm = app.getResources().getDisplayMetrics();
        int size = dp(64);
        moveTo(leftSide ? -size / 2 : dm.widthPixels - size / 2, lp.y);
        head.setAlpha(0.6f);
    }

    /** জানালা খোলা থাকলে তার ওপরে ডানদিকে */
    private static void besideWindow() {
        if (head == null) return;
        ui.removeCallbacks(autoDock);
        head.setAlpha(1f);
        moveTo(app.getResources().getDisplayMetrics().widthPixels - dp(72), 0);
    }

    private static ValueAnimator mover;

    private static void moveTo(int target, int y) {
        if (head == null) return;
        if (mover != null) mover.cancel();
        DisplayMetrics dm = app.getResources().getDisplayMetrics();
        lp.y = Math.max(0, Math.min(y, dm.heightPixels - dp(64) - dp(48)));
        ValueAnimator va = ValueAnimator.ofInt(lp.x, target);
        mover = va;
        va.setDuration(180);
        va.addUpdateListener(an -> {
            lp.x = (int) an.getAnimatedValue();
            update();
        });
        va.start();
    }

    private static void showClose() {
        if (closeView != null) return;
        try {
            TextView x = new TextView(app);
            x.setText("✕");
            x.setTextColor(Color.WHITE);
            x.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
            x.setGravity(Gravity.CENTER);
            GradientDrawable bg = new GradientDrawable();
            bg.setShape(GradientDrawable.OVAL);
            bg.setColor(0xAA111827);
            bg.setStroke(dp(2), Color.WHITE);
            x.setBackground(bg);
            WindowManager.LayoutParams cp = new WindowManager.LayoutParams(dp(64), dp(64), overlayType(),
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                    PixelFormat.TRANSLUCENT);
            cp.gravity = Gravity.TOP | Gravity.START;
            DisplayMetrics dm = app.getResources().getDisplayMetrics();
            cp.x = dm.widthPixels / 2 - dp(32);
            cp.y = dm.heightPixels - dp(110) - dp(32);
            closeView = x;
            wm.addView(closeView, cp);
        } catch (Throwable t) {
            closeView = null;
        }
    }

    private static void highlightClose(boolean on) {
        if (closeView == null) return;
        closeView.setScaleX(on ? 1.3f : 1f);
        closeView.setScaleY(on ? 1.3f : 1f);
    }

    private static void hideClose() {
        if (closeView == null) return;
        try {
            wm.removeView(closeView);
        } catch (Throwable ignored) {
        }
        closeView = null;
    }

    /** চাপলে: জানালা বন্ধ থাকলে খোলে, একই চ্যাট খোলা থাকলে বন্ধ হয়ে কিনারায় যায় */
    private static void toggle() {
        if (window != null && currentChat != null && currentChat.equals(windowChat)) {
            window.finish();
            return; // windowHidden() হেডটাকে কিনারায় নেয়
        }
        if (current == null || app == null) return;
        try {
            Intent i = new Intent(Intent.ACTION_VIEW)
                    .setClassName(app.getPackageName(), app.getPackageName() + ".ChatWindowActivity")
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ChatNotifier.putExtras(i, current);
            i.putExtra("sm_window", true);
            windowChat = currentChat;
            app.startActivity(i);
            count = 0;
            if (badge != null) badge.setVisibility(View.GONE);
        } catch (Throwable t) {
            Log.e(TAG, "open", t);
        }
    }

    /** ChatWindowActivity-র onStart / onStop থেকে */
    public static void windowShown(Activity a) {
        window = a;
        besideWindow();
    }

    public static void windowHidden(Activity a) {
        if (window != a) return;
        window = null;
        if (windowChat != null && windowChat.equals(ChatBubblesPlugin.openChatId)) ChatBubblesPlugin.openChatId = null;
        dock();
    }

    /** চ্যাটটা পড়া হচ্ছে: ছোট জানালায় হলে হেড থাকে (শুধু সংখ্যা মোছে), মূল অ্যাপে হলে হেড সরে যায় */
    static void removeFor(String chatId) {
        if (chatId == null || !chatId.equals(currentChat)) return;
        if (window != null && chatId.equals(windowChat)) {
            count = 0;
            if (badge != null) badge.setVisibility(View.GONE);
        } else {
            removeAll();
        }
    }

    static void removeAll() {
        ui.removeCallbacks(autoDock);
        if (mover != null) mover.cancel();
        hideClose();
        if (head != null && wm != null) {
            try {
                wm.removeView(head);
            } catch (Throwable ignored) {
            }
        }
        head = null;
        count = 0;
        currentChat = null;
        current = null;
        if (window != null) window.finish();
    }
}
