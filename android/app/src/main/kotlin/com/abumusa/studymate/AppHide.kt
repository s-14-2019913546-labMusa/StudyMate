package com.abumusa.studymate

import android.app.ActivityManager
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import org.json.JSONArray
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * অ্যাপ লুকানো: হোম স্ক্রিনে StudyMate-এর জায়গায় "Calculator" আইকন, আর কোনো নোটিফিকেশন/অ্যালার্ম নয়।
 * আইকন পুরো সরিয়ে ফেলা Android 10+ এ নির্ভরযোগ্য নয়, তাই ছদ্মবেশ: এটা সব ফোনে চলে।
 */
object AppHide {
    private const val FLN = "com.dexterous.flutterlocalnotifications"

    private fun name(ctx: Context, cls: String) = ComponentName(ctx.packageName, cls)
    private fun put(ctx: Context, cls: String, state: Int) =
        ctx.packageManager.setComponentEnabledSetting(name(ctx, cls), state, PackageManager.DONT_KILL_APP)

    fun isOn(ctx: Context) = ctx.packageManager.getComponentEnabledSetting(
        name(ctx, "${ctx.packageName}.CalculatorIcon")
    ) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

    private var pending: Boolean? = null

    /**
     * চলতি আইকন বন্ধ করলে ফোন অ্যাপের পর্দাও সাথে সাথে বন্ধ করে দেয়।
     * তাই বদলটা জমা রেখে অ্যাপ থেকে বের হওয়ার সময় (RootActivity.onStop) করা হয়।
     */
    fun request(on: Boolean) {
        pending = on
    }

    fun applyPending(ctx: Context) {
        val on = pending ?: return
        pending = null
        if (on != isOn(ctx)) {
            set(ctx, on)
            KeepAliveService.sync(ctx) // লুকানো থাকলে এর নোটিফিকেশনও নয়
        }
    }

    private fun set(ctx: Context, on: Boolean) {
        val pkg = ctx.packageName
        val enabled = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        val disabled = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val normal = PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        val quiet = listOf(
            "$FLN.ScheduledNotificationReceiver", "$FLN.ScheduledNotificationBootReceiver", "$pkg.StudyWidgetProvider",
        )
        if (on) {
            put(ctx, "$pkg.CalculatorIcon", enabled)
            put(ctx, "$pkg.MainActivity", disabled)
            quiet.forEach { put(ctx, it, disabled) }
            (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancelAll()
        } else {
            put(ctx, "$pkg.MainActivity", normal)
            put(ctx, "$pkg.CalculatorIcon", normal)
            dropMissed(ctx)
            quiet.forEach { put(ctx, it, normal) }
            // প্লাগইন ফোন চালু হওয়ার পরে যেভাবে রিমাইন্ডার আবার বসায়, সেটাই ডাকা
            ctx.sendBroadcast(
                Intent("com.htc.intent.action.QUICKBOOT_POWERON")
                    .setComponent(name(ctx, "$FLN.ScheduledNotificationBootReceiver"))
            )
        }
        hideFromRecents(ctx, on)
    }

    fun hideFromRecents(ctx: Context, on: Boolean) {
        (ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
            .appTasks.forEach { it.setExcludeFromRecents(on) }
    }

    /** লুকানো থাকার সময় পেরিয়ে যাওয়া রিমাইন্ডার বাদ (নইলে ফেরার সাথে সাথে সব একসাথে বাজত); বারবার হওয়াগুলো পরের বারে */
    private fun dropMissed(ctx: Context) {
        val prefs = ctx.getSharedPreferences("scheduled_notifications", Context.MODE_PRIVATE)
        val raw = prefs.getString("scheduled_notifications", null) ?: return
        try {
            prefs.edit().putString("scheduled_notifications", upcoming(raw, ZonedDateTime.now())).commit()
        } catch (e: Exception) {
            android.util.Log.e("AppHide", "dropMissed", e)
        }
    }

    internal fun upcoming(raw: String, now: ZonedDateTime): String {
        val out = JSONArray()
        val all = JSONArray(raw)
        for (i in 0 until all.length()) {
            val n = all.getJSONObject(i)
            val at = n.optString("scheduledDateTime")
            val zone = n.optString("timeZoneName")
            if (at.isEmpty() || zone.isEmpty()) {
                out.put(n)
                continue
            }
            val z = ZoneId.of(zone)
            var t = LocalDateTime.parse(at)
            val limit = now.withZoneSameInstant(z).toLocalDateTime()
            if (!t.isAfter(limit)) {
                val first = t
                var k = 0L
                while (!t.isAfter(limit)) {
                    k++
                    t = when (n.optString("matchDateTimeComponents")) {
                        "Time" -> first.plusDays(k)
                        "DayOfWeekAndTime" -> first.plusWeeks(k)
                        "DayOfMonthAndTime" -> first.plusMonths(k)
                        "DateAndTime" -> first.plusYears(k)
                        else -> break
                    }
                }
                if (!t.isAfter(limit)) continue
                n.put("scheduledDateTime", t.toString().let { if (it.length == 16) "$it:00" else it })
            }
            out.put(n)
        }
        return out.toString()
    }
}
