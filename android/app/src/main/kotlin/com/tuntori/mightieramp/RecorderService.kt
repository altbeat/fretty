package com.tuntori.mightieramp

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.SystemClock

/** Keeps the recorder alive without the app, and puts it in the shade. */
class RecorderService : Service() {
    companion object {
        private const val CHANNEL = "recorder"
        private const val ID = 7
        private const val RECORD = "record"
        private const val STOP = "stop"
        private const val CLOSE = "close"
        private const val SWIPED = "swiped"

        fun start(app: Context) {
            val i = Intent(app, RecorderService::class.java)
            if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(i) else app.startService(i)
        }

        private var running: RecorderService? = null

        /** Runs also as one that receives other apps' sound, then begins. */
        fun withMusic(): Boolean {
            val s = running ?: return false
            return try {
                s.show(music = true)
                MusicFeed.begin()
                true
            } catch (e: Exception) {
                android.util.Log.w("FrettyService", "music", e)
                false
            }
        }

        fun withoutMusic() {
            if (Recorder.armed) try {
                running?.show(music = false)
            } catch (e: Exception) {
                // it simply stays as it is
            }
        }

        fun stop(app: Context) {
            app.stopService(Intent(app, RecorderService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = this
        Recorder.attach(this)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Recorder", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Record and stop buttons while the amp is plugged in"
                    setShowBadge(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                })
        }
        Recorder.onNotify = { if (Recorder.armed) manager.notify(ID, build()) }
    }

    private val manager get() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        show(MusicFeed.on)
        when (intent?.action) {
            RECORD -> Recorder.record()
            STOP -> Recorder.stop()
            CLOSE -> Recorder.close()
            SWIPED -> manager.notify(ID, build())
        }
        if (!Recorder.armed) stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = null
        Recorder.onNotify = null
        super.onDestroy()
    }

    private fun show(music: Boolean) {
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or
                (if (music) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0))
        } else {
            startForeground(ID, build())
        }
    }

    private fun act(action: String): PendingIntent = PendingIntent.getService(
        this, action.hashCode(), Intent(this, RecorderService::class.java).setAction(action),
        PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0))

    @Suppress("DEPRECATION")
    private fun build(): Notification {
        val on = Recorder.state == Recorder.State.RECORDING
        val open = PendingIntent.getActivity(
            this, 1, Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
        else Notification.Builder(this)
        b.setSmallIcon(R.drawable.ic_recorder)
            .setContentTitle(if (on) "Recording the amp" else "Ready to record the amp")
            .setContentText(
                if (Recorder.problem.isNotEmpty()) Recorder.problem
                else if (on) Recorder.label else "Tap Record when you are")
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setDeleteIntent(act(SWIPED))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setColor(0xFFD4490C.toInt())
        if (on) {
            b.setShowWhen(true).setUsesChronometer(true)
                .setWhen(System.currentTimeMillis() -
                    (SystemClock.elapsedRealtime() - Recorder.startedAt))
        } else {
            b.setShowWhen(false)
        }
        if (Build.VERSION.SDK_INT >= 31) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (on) {
            b.addAction(R.drawable.ic_recorder, "Stop and save", act(STOP))
        } else {
            b.addAction(R.drawable.ic_recorder, "Record", act(RECORD))
            b.addAction(R.drawable.ic_recorder, "Close", act(CLOSE))
        }
        return b.build()
    }
}
