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
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * Programador nativo de notificaciones de Brief para producción.
 *
 * Regla estricta de disparo:
 *   1. Día establecido: SOLO Lunes, Miércoles o Viernes (Sábado y Domingo de descanso total).
 *   2. Máximo 1 notificación por día (se valida contra `last_shown_date`).
 *   3. SOLO cuando el usuario está FUERA de la aplicación (`!isAppInForeground`).
 *
 * Rotación:
 *   - Alterna retos variables semanales + notificaciones recurrentes mensuales.
 *   - Cuando termina la cola principal, usa las notificaciones reservadas de Domingo como reemplazo.
 */
class BriefNotificationReceiver : BroadcastReceiver() {

    data class BriefNotifEntry(
        val title: String,
        val body: String,
        val challengeTag: String = ""
    )

    companion object {
        private const val PREFS_NAME = "drafting_brief_notif_prefs"
        private const val KEY_ENABLED = "brief_schedule_enabled"
        private const val KEY_CURSOR = "brief_notif_cursor"
        private const val KEY_LAST_SHOWN_DATE = "brief_last_shown_date"
        private const val KEY_IN_FOREGROUND = "app_in_foreground"
        private const val CHANNEL_ID = "DraftingBriefTrendsChannel"
        private const val REQUEST_CODE_ALARM = 7042

        // Hora objetivo en días activos (Lunes / Miércoles / Viernes): 7:00 PM hora local
        private const val TARGET_HOUR = 19
        private const val TARGET_MINUTE = 0
        private const val LATEST_RETRY_HOUR = 22
        private const val FOREGROUND_RETRY_MS = 30 * 60 * 1000L // 30 min si estaba dentro de la app

        @Volatile
        private var appInForegroundMemory: Boolean = false

        private val ALLOWED_DAYS = setOf(
            Calendar.MONDAY,
            Calendar.WEDNESDAY,
            Calendar.FRIDAY
        )

        // Cola principal (Retos variables semanales + Recurrentes mensuales)
        private val PRIMARY_QUEUE = listOf(
            BriefNotifEntry(
                "🐉 Reto de hoy: La mejor robada de Barón",
                "Sube ese smite imposible o robo a ciegas a Brief y hazte viral.",
                "robodebaron"
            ),
            BriefNotifEntry(
                "🎥 Reto de hoy: Un día como jugador de LoL",
                "Grábate 15s de tu día jugando, súbelo a Brief y aumenta tus seguidores en redes.",
                "undiacomololero"
            ),
            BriefNotifEntry(
                "💰 Gana \$1.00 USD por cada 1,000 visualizaciones en Brief",
                "Tus jugadas cortas pueden hacerse virales y generar ingresos reales en Drafting."
            ),
            BriefNotifEntry(
                "🔄 Reto de hoy: ¿Remontada épica?",
                "Cuando el nexo estaba a 1 golpe y aun así ganaron. Muéstrala en Brief.",
                "remontada"
            ),
            BriefNotifEntry(
                "📣 Haz que más gente te conozca",
                "Vincula tu TikTok, Twitch o YouTube: ponemos un botón directo a tu canal en tu Brief."
            ),
            BriefNotifEntry(
                "⚡ Reto de hoy: Tu mejor outplay 1v2 o 1v3",
                "Presume tus mecánicas cuando te gankearon y saliste vivo.",
                "outplay"
            ),
            BriefNotifEntry(
                "🚀 Sube tu primer video en Drafting",
                "Comparte una jugada corta o un momento de tu día en Brief y empieza a crecer."
            ),
            BriefNotifEntry(
                "🏃 Reto de hoy: Escape a 1 HP que nadie creyó",
                "Salir vivo con un píxel de vida merece volverse tendencia en Brief.",
                "1hp"
            ),
            BriefNotifEntry(
                "🔥 ¿Tu jugada puede ser tendencia hoy?",
                "Miles de invocadores ven Brief cada semana. Sube un clip de 5 a 60s y destaca."
            ),
            BriefNotifEntry(
                "✨ Reto de hoy: El combo más limpio con tu main",
                "Enseña en 10 segundos por qué dominas a tu campeón favorito.",
                "combo"
            ),
            BriefNotifEntry(
                "🎯 Lleva seguidores nuevos a tus redes desde Drafting",
                "Convierte tus partidas de LoL y Wild Rift en audiencia real para tu TikTok o Twitch."
            ),
            BriefNotifEntry(
                "🌙 Reto de hoy: Jugando rankeds de madrugada",
                "Graba un clip rápido de tu mood jugando de noche y súbelo a Brief.",
                "rankedsdenoche"
            )
        )

        // Cola de reemplazo (notificaciones que eran de Domingo, usadas cuando se agota la cola principal)
        private val SUNDAY_REPLACEMENT_QUEUE = listOf(
            BriefNotifEntry(
                "🏆 Reto especial: Pentakill o jugada de la semana",
                "Sube el clip del que más orgulloso estés y compite por hacerte viral en Brief.",
                "pentakill"
            ),
            BriefNotifEntry(
                "🎙️ Reto especial: Convénceme de jugar tu main en 15s",
                "Habla a cámara o muestra una jugada explicando por qué tu main está roto.",
                "mimain"
            ),
            BriefNotifEntry(
                "🌟 Reto especial: Tu clip más viral del mes",
                "Sube tu mejor jugada, lleva tráfico directo a tus redes y gana \$1.00 USD por cada 1,000 vistas.",
                "tendencia"
            ),
            BriefNotifEntry(
                "🚀 Reto especial: Preséntate a la comunidad de Drafting",
                "Di qué rol juegas, vincula tu canal y suma nuevos seguidores hoy en Brief.",
                "comunidad"
            )
        )

        private val FULL_ROTATION_QUEUE: List<BriefNotifEntry> =
            PRIMARY_QUEUE + SUNDAY_REPLACEMENT_QUEUE

        fun setAppInForeground(context: Context, inForeground: Boolean) {
            appInForegroundMemory = inForeground
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_IN_FOREGROUND, inForeground).apply()
        }

        fun isAppInForeground(context: Context): Boolean {
            if (appInForegroundMemory) return true
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return prefs.getBoolean(KEY_IN_FOREGROUND, false)
        }

        fun enableSchedule(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_ENABLED, true).apply()
            scheduleNextAllowedSlot(context)
        }

        fun disableSchedule(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_ENABLED, false).apply()
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.cancel(buildAlarmPendingIntent(context))
        }

        private fun todayDateKey(cal: Calendar = Calendar.getInstance()): String {
            return SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(cal.timeInMillis))
        }

        private fun buildAlarmPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, BriefNotificationReceiver::class.java)
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            return PendingIntent.getBroadcast(context, REQUEST_CODE_ALARM, intent, flags)
        }

        /**
         * Calcula el próximo Lunes, Miércoles o Viernes a las 19:00 hora local.
         * Si hoy es L/X/V, aún no han pasado las 19:00 y no se mostró hoy, programa hoy a las 19:00.
         * Nunca programa en Sábado ni Domingo.
         */
        private fun scheduleNextAllowedSlot(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val now = Calendar.getInstance()
            val todayKey = todayDateKey(now)
            val alreadyShownToday = prefs.getString(KEY_LAST_SHOWN_DATE, "") == todayKey

            val next = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, TARGET_HOUR)
                set(Calendar.MINUTE, TARGET_MINUTE)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }

            // Si hoy no es día permitido, ya se mostró hoy o ya pasó la hora objetivo, avanzar al siguiente día permitido
            if (!ALLOWED_DAYS.contains(now.get(Calendar.DAY_OF_WEEK)) ||
                alreadyShownToday ||
                next.timeInMillis <= now.timeInMillis
            ) {
                do {
                    next.add(Calendar.DAY_OF_YEAR, 1)
                } while (!ALLOWED_DAYS.contains(next.get(Calendar.DAY_OF_WEEK)))
            }

            scheduleAlarmAt(context, next.timeInMillis)
        }

        private fun scheduleAlarmAt(context: Context, triggerAtMillis: Long) {
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pi = buildAlarmPendingIntent(context)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
                } else {
                    am.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
                }
            } catch (_: Exception) {
                am.set(AlarmManager.RTC_WAKEUP, triggerAtMillis, pi)
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, true)) return

        val now = Calendar.getInstance()
        val dayOfWeek = now.get(Calendar.DAY_OF_WEEK)
        val todayKey = todayDateKey(now)

        // Regla 1: Solo días establecidos (Lunes, Miércoles, Viernes). Sábado y Domingo descansan.
        if (!ALLOWED_DAYS.contains(dayOfWeek)) {
            scheduleNextAllowedSlot(context)
            return
        }

        // Regla 2: Máximo 1 notificación por día (si ya se mostró hoy, saltar al próximo día permitido).
        if (prefs.getString(KEY_LAST_SHOWN_DATE, "") == todayKey) {
            scheduleNextAllowedSlot(context)
            return
        }

        // Regla 3: SOLO si el usuario está FUERA de la app.
        if (isAppInForeground(context)) {
            // No molestar dentro de la app. Reintentar en 30 min si aún es horario razonable del mismo día.
            if (now.get(Calendar.HOUR_OF_DAY) < LATEST_RETRY_HOUR) {
                scheduleAlarmAt(context, System.currentTimeMillis() + FOREGROUND_RETRY_MS)
            } else {
                scheduleNextAllowedSlot(context)
            }
            return
        }

        // Todas las reglas cumplidas: mostrar notificación única del día y avanzar cursor.
        val cursor = prefs.getInt(KEY_CURSOR, 0)
        val entry = FULL_ROTATION_QUEUE[cursor % FULL_ROTATION_QUEUE.size]

        prefs.edit()
            .putString(KEY_LAST_SHOWN_DATE, todayKey)
            .putInt(KEY_CURSOR, (cursor + 1) % FULL_ROTATION_QUEUE.size)
            .apply()

        showBriefHeadsUpNotification(
            context = context,
            title = entry.title,
            body = entry.body,
            challengeTag = entry.challengeTag,
            notifId = 3100 + (cursor % 100)
        )

        // Programar el siguiente día permitido (Lunes, Miércoles o Viernes)
        scheduleNextAllowedSlot(context)
    }

    private fun showBriefHeadsUpNotification(
        context: Context,
        title: String,
        body: String,
        challengeTag: String,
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
                    description = "Retos semanales, viralidad y notificaciones de Brief"
                    enableVibration(true)
                }
                nm.createNotificationChannel(channel)
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
                putExtra("open_brief_upload", true)
                putExtra("brief_challenge_tag", challengeTag)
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
