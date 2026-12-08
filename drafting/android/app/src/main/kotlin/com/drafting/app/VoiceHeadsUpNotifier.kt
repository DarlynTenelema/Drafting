package com.drafting.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/**
 * Despliega una notificación tipo banner superior (Heads-Up, estilo WhatsApp)
 * cuando un compañero de tu draft quiere sincronizar el chat de voz.
 */
object VoiceHeadsUpNotifier {

    const val CHANNEL_ID = "DraftingVoicePingChannel"
    private const val NOTIFICATION_ID = 4042

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Invitaciones de Voz en Draft",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Avisos rápidos en pantalla cuando un compañero de tu draft quiere hablar por voz."
            enableVibration(true)
        }
        manager.createNotificationChannel(channel)
    }

    fun showDraftPing(
        context: Context,
        hostNickname: String,
        hostCardColor: String
    ) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return

        ensureChannel(context)

        val badge = when (hostCardColor.lowercase()) {
            "green" -> "🟢"
            "yellow" -> "🟡"
            "orange" -> "🟠"
            "red" -> "🔴"
            else -> "🔵"
        }

        val tapIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
            putExtra("open_voice_hub", true)
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            NOTIFICATION_ID,
            tapIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val safeHost = hostNickname.ifBlank { "Un aliado" }
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("🎙️ $badge $safeHost quiere hablar en tu Draft")
            .setContentText("Toca la burbuja para capturar tu pantalla y sincronizar la llamada.")
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .bigText("Toca la burbuja de Drafting para capturar el draft y sincronizar automáticamente la llamada de voz.")
            )
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setAutoCancel(true)
            .setTimeoutAfter(45_000L)
            .setContentIntent(pendingIntent)
            .build()

        manager.notify(NOTIFICATION_ID, notification)
    }
}
