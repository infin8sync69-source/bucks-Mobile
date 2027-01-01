package com.bucks.app.data

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import com.bucks.app.R
import java.time.Instant
import java.time.ZoneId

/**
 * Plans (Brief 3): a reminder on this phone about an hour before the option I picked. No server cron: the alarm lives on the phone
 * (the platform's AlarmManager, no new SDK) and rings through [Push.show], which stays silent when notifications are refused.
 * Every time a plan loads, [sync] puts the alarm where the plan says: moved for another option, gone for "Can't", a cancelled plan or
 * one I can no longer see. Alarms don't survive a restart of the phone; the next time the chat loads the plan sets it again.
 */
object PlanReminders {
    private const val EXTRA_TITLE = "plan_title"; private const val EXTRA_BODY = "plan_body"; private const val EXTRA_PLAN = "plan_id"

    private fun intent(ctx: Context, planId: String) = Intent(ctx, PlanReminderReceiver::class.java)
        .setAction("com.bucks.app.PLAN_REMINDER").setData(Uri.parse("bucks-plan://reminder/${planId.lowercase()}"))

    private fun pending(ctx: Context, i: Intent, create: Boolean): PendingIntent? =
        PendingIntent.getBroadcast(ctx, 0, i, PendingIntent.FLAG_IMMUTABLE or (if (create) PendingIntent.FLAG_UPDATE_CURRENT else PendingIntent.FLAG_NO_CREATE))

    /** Sets, moves or clears this plan's reminder to match [plan]. */
    fun sync(ctx: Context, plan: PlanView, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()) {
        val target = PlanRules.reminderFor(plan, now) ?: return cancel(ctx, plan.id)
        val (choice, fireAt) = target
        val o = plan.options[choice]
        val body = Str.get(R.string.plan_reminder_body, plan.title, o.place, PlanRules.clockText(o.instant ?: return cancel(ctx, plan.id), zone))
        val i = intent(ctx, plan.id).putExtra(EXTRA_TITLE, Str.get(R.string.plan_reminder_title)).putExtra(EXTRA_BODY, body).putExtra(EXTRA_PLAN, plan.id)
        val pi = pending(ctx, i, create = true) ?: return
        runCatching { (ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, fireAt.toEpochMilli(), pi) }
    }

    fun cancel(ctx: Context, planId: String) {
        val pi = pending(ctx, intent(ctx, planId), create = false) ?: return
        runCatching { (ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pi) }; pi.cancel()
    }

    internal fun show(ctx: Context, i: Intent) {
        val plan = i.getStringExtra(EXTRA_PLAN)?.takeIf { it.isNotBlank() } ?: return
        val title = i.getStringExtra(EXTRA_TITLE) ?: return
        Push.show(ctx, type = "social", title = title, body = i.getStringExtra(EXTRA_BODY).orEmpty(), route = "plan/$plan", quiet = false)
    }
}

/** Rings a plan reminder set by [PlanReminders]. */
class PlanReminderReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        Str.init(ctx)
        runCatching { PlanReminders.show(ctx, intent) }
    }
}
