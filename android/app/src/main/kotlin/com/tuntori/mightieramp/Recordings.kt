package com.tuntori.mightieramp

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import java.io.File
import java.util.concurrent.Executors

/** Finished recordings. They live in the phone's Music/Fretty folder. */
object Recordings {
    private const val TAG = "FrettyRecordings"
    private const val FOLDER = "Music/Fretty/"
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    /** Where a recording is written while it runs. */
    fun workFolder(app: Context): File =
        File(app.getExternalFilesDir(null) ?: app.filesDir, "recording").apply { mkdirs() }

    private fun oldFolder(app: Context): File =
        File(app.getExternalFilesDir(Environment.DIRECTORY_MUSIC) ?: app.filesDir, "Fretty")
            .apply { mkdirs() }

    /** After a crash or an empty battery: save what was recorded until then. */
    fun rescue(app: Context, done: () -> Unit) {
        val left = workFolder(app).listFiles()?.filter { it.name.endsWith(".wav") } ?: return
        for (f in left) worker.execute {
            try {
                if (WavWriter.repair(f)) {
                    move(app, f)
                    done()
                } else {
                    f.delete()
                }
            } catch (e: Exception) {
                Log.w(TAG, "rescue", e)
            }
        }
    }

    fun publish(app: Context, file: File, done: () -> Unit) = worker.execute {
        try {
            move(app, file)
        } catch (e: Exception) {
            // it stays in the work folder and is tried again on the next start
            Log.w(TAG, "publish", e)
        }
        done()
    }

    private fun move(app: Context, file: File) {
        if (Build.VERSION.SDK_INT < 29) {
            val to = File(oldFolder(app), file.name)
            if (!file.renameTo(to)) {
                file.copyTo(to, overwrite = true)
                file.delete()
            }
            return
        }
        val resolver = app.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, file.name)
            put(MediaStore.Audio.Media.MIME_TYPE, "audio/x-wav")
            put(MediaStore.Audio.Media.RELATIVE_PATH, FOLDER)
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection(), values) ?: throw java.io.IOException("no entry")
        try {
            resolver.openOutputStream(uri)!!.use { out ->
                file.inputStream().use { it.copyTo(out, 1 shl 16) }
            }
            values.clear()
            values.put(MediaStore.Audio.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        file.delete()
    }

    private fun collection(): Uri =
        if (Build.VERSION.SDK_INT >= 29)
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI

    fun list(app: Context, answer: (List<Map<String, Any>>) -> Unit) = worker.execute {
        val found = try {
            if (Build.VERSION.SDK_INT >= 29) listNew(app) else listOld(app)
        } catch (e: Exception) {
            Log.w(TAG, "list", e)
            emptyList()
        }
        main.post { answer(found) }
    }

    private fun listOld(app: Context) = (oldFolder(app).listFiles() ?: arrayOf())
        .filter { it.name.endsWith(".wav") }
        .sortedByDescending { it.lastModified() }
        .map { f ->
            val head = ByteArray(44)
            f.inputStream().use { it.read(head) }
            mapOf("id" to f.path, "name" to f.name.removeSuffix(".wav"),
                "ms" to WavWriter.duration(head, f.length()))
        }

    private fun listNew(app: Context): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        app.contentResolver.query(
            collection(),
            arrayOf(MediaStore.Audio.Media._ID, MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.SIZE),
            "${MediaStore.Audio.Media.RELATIVE_PATH}=? AND ${MediaStore.Audio.Media.IS_PENDING}=0",
            arrayOf(FOLDER),
            "${MediaStore.Audio.Media.DATE_ADDED} DESC, ${MediaStore.Audio.Media._ID} DESC"
        )?.use { c ->
            while (c.moveToNext()) {
                val uri = ContentUris.withAppendedId(collection(), c.getLong(0))
                var ms = 0L
                try {
                    app.contentResolver.openInputStream(uri)?.use {
                        val head = ByteArray(44)
                        if (it.read(head) == 44) ms = WavWriter.duration(head, c.getLong(2))
                    }
                } catch (e: Exception) {
                    continue // the file is gone
                }
                out += mapOf("id" to uri.toString(),
                    "name" to (c.getString(1) ?: "").removeSuffix(".wav"), "ms" to ms)
            }
        }
        return out
    }

    fun delete(app: Context, id: String) {
        if (id == playing) stopPlaying()
        try {
            if (id.startsWith("content:")) app.contentResolver.delete(Uri.parse(id), null, null)
            else File(id).delete()
        } catch (e: Exception) {
            Log.w(TAG, "delete", e)
        }
    }

    fun share(app: Context, id: String) {
        if (!id.startsWith("content:")) return
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "audio/x-wav"
            putExtra(Intent.EXTRA_STREAM, Uri.parse(id))
            clipData = android.content.ClipData.newRawUri("", Uri.parse(id))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        app.startActivity(Intent.createChooser(send, null)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }

    // ------------------------------------------------------------- listening

    private var player: MediaPlayer? = null
    var playing: String? = null
        private set
    var onPlaying: (() -> Unit)? = null

    fun play(app: Context, id: String) {
        stopPlaying()
        try {
            player = MediaPlayer().apply {
                if (id.startsWith("content:")) setDataSource(app, Uri.parse(id)) else setDataSource(id)
                setAudioAttributes(android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC).build())
                if (Build.VERSION.SDK_INT >= 28 && Recorder.armed && !MusicFeed.on) {
                    // the default would be the USB port that we are holding
                    preferredDevice = Recorder.audibleOutput()
                }
                setOnCompletionListener { stopPlaying() }
                setOnErrorListener { _, _, _ -> stopPlaying(); true }
                setOnPreparedListener { it.start() }
                prepareAsync()
            }
            playing = id
        } catch (e: Exception) {
            Log.w(TAG, "play", e)
            player?.release()
            player = null
        }
        onPlaying?.invoke()
    }

    fun stopPlaying() {
        if (player == null) return
        player?.release()
        player = null
        playing = null
        onPlaying?.invoke()
    }
}
