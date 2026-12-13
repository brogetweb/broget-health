package com.broget.broget_ai

import io.flutter.embedding.android.FlutterActivity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("health_broget_reminders", "Health Broget reminders", NotificationManager.IMPORTANCE_HIGH)
            channel.description = "Food, water and routine reminders you enable in settings"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }
}
