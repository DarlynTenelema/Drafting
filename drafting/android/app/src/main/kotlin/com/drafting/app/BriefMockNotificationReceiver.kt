package com.drafting.app

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * Receiver nativo de pruebas MOCK para Brief:
 * Dispara una notificación heads-up real fuera de la app cada 10 segundos
 * (incluso cuando la app está minimizada o en segundo plano), alternando entre
 * retos semanales y notificaciones recurrentes mensuales.
 */
class BriefMockNotificationReceiver : BroadcastReceiver() {

    companion object {
        private const val PREFS_NAME = "drafting_brief_mock_prefs"
        private const val KEY_ACTIVE = "mock_active"
        private const val KEY_CURSOR = "mock_cursor"
        private const val CHANNEL_ID = "DraftingBriefTrendsChannel"
        private const val INTERVAL_MS = 10_000L
        private const val REQUEST_CODE_ALARM = 7041

        private val MOCK_QUEUE = listOf(
            Pair(
                "🐉 Reto de hoy: La mejor robada de Barón",
                "Sube ese smite imposible o robo a ciegas a Brief y hazte viral."
            ),
            Pair(
                "🚀 Sube tu primer video en Drafting",
                "Comparte una jugada corta o un momento de tu día en Brief y empieza a crecer."
            ),
            Pair(
                "🔄 Reto de hoy: ¿Remontada épica?",
                "Cuando el nexo estaba a 1 golpe y ganaron. Muéstrala en Brief."
            ),
            Pair(
                "📣 Haz que más gente te conozca",
                "Vincula tu TikTok, Twitch o YouTube: ponemos un botón directo a tu canal en tu video."
            ),
            Pair(
                "🎥 Reto de hoy: Un día como jugador de LoL",
                "Grábate 15s de tu día jugando, súbelo a Brief y aumenta tus seguidores en redes."
            ),
            Pair(
                "💰 Gana \$1.00 USD por cada 1,000 visualizaciones en Brief",
                "Tus jugadas cortas pueden volverse tendencia y generar ingresos reales."
            ),
            Pair(
                "⚡ Reto de hoy: Tu mejor outplay 1v2 o 1v3",
                "Presume tus mecánicas cuando te gankearon y saliste vivo."
            ),
            Pair(
                "🔥 ¿Tu jugada puede ser tendencia hoy?",
                "Miles de invocadores ven Brief cada semana. Sube un clip de 5 a 60s y destaca."
            )
        )

        fun start(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_ACTIVE, true).apply()
            scheduleNext(context, INTERVAL_MS)
        }

        fun stop(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_ACTIVE, false).apply()
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.cancel(buildAlarmPendingIntent(context))
        }

        private fun buildAlarmPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, BriefMockNotificationReceiver::class.java)
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            return PendingIntent.getBroadcast(context, REQUEST_CODE_ALARM, intent, flags)
        }

        private fun scheduleNext(context: Context, delayMs: Long) {
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val triggerAt = System.currentTimeMillis() + delayMs
            val pi = buildAlarmPendingIntent(context)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
                } else {
                    am.set(AlarmManager.RTC_WAKEUP, triggerAt, pi)
                }
            } catch (_: Exception) {
                am.set(AlarmManager.RTC_WAKEUP, triggerAt, pi)
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ACTIVE, false)) return

        val cursor = prefs.getInt(KEY_CURSOR, 0)
        val item = MOCK_QUEUE[cursor % MOCK_QUEUE.size]
        prefs.edit().putInt(KEY_CURSOR, cursor + 1).apply()

        showBriefHeadsUpNotification(context, item.first, item.second, 3000 + (cursor % 50))
        scheduleNext(context, INTERVAL_MS)
    }

    private fun showBriefHeadsUpNotification(
        context: Context,
        title: String,
        body: String,
        notifId: Int
    ) {
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Retos y Tendencias de Brief",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Retos diarios, viralidad y notificaciones de Brief"
                    enableVibration(true)
                }
                nm.createNotificationChannel(channel)
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
                putExtra("open_brief_upload", true)
            }
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pendingIntent = PendingIntent.getActivity(context, notifId, launchIntent, pendingFlags)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            val notification = builder
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setSmallIcon(R.mipmap.ic_launcher)
                .setAutoCancel(true)
                .setDefaults(Notification.DEFAULT_ALL)
                .setContentIntent(pendingIntent)
                .build()

            nm.notify(notifId, notification)
        } catch (_: Exception) {}
    }
}
