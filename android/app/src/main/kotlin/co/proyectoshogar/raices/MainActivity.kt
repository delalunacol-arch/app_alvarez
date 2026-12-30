package co.proyectoshogar.raices

import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("raices_alarmas_urgentes", "Alarmas familiares urgentes", NotificationManager.IMPORTANCE_HIGH)
            channel.enableVibration(true)
            channel.vibrationPattern = longArrayOf(0, 350, 180, 350)
            channel.setSound(Uri.parse("android.resource://$packageName/raw/alarm_urgent"),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
}
