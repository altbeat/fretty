// (c) 2020-2021 Dian Iliev (Tuntorius)
// This code is licensed under MIT license (see LICENSE.md for details)

package com.tuntori.mightieramp

import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.GeneratedPluginRegistrant
import io.flutter.embedding.engine.plugins.shim.ShimPluginRegistry

import io.flutter.view.FlutterMain
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

import android.content.Intent
import android.app.Activity
import android.net.Uri

import java.io.BufferedWriter
import java.io.OutputStream
import java.io.OutputStreamWriter

import java.io.BufferedReader
import java.io.InputStream
import java.io.InputStreamReader
import java.io.DataOutputStream

import java.nio.ShortBuffer

class MainActivity: FlutterActivity() {
    
    internal var WRITE_REQUEST_CODE = 77777 //unique request code
    internal var OPEN_REQUEST_CODE = 22222
    internal var OPEN_REQUEST_CODE_BYTEARRAY = 33333
    internal var _result: Result? = null
    internal var _data: String = ""
    internal var _dataBa: ByteArray? = null
    internal var saveByteArray:Boolean = false 

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        GeneratedPluginRegistrant.registerWith(flutterEngine);

        configureFileSaveAPI(flutterEngine);
        configureRecorder(flutterEngine)
    }


    private fun recorderState(): Map<String, Any?> = mapOf(
        "state" to Recorder.state.name,
        "problem" to Recorder.problem,
        "details" to Recorder.details,
        "sound" to Recorder.soundGoesTo(),
        "last" to Recorder.last,
        "developer" to (android.provider.Settings.Global.getInt(contentResolver,
            android.provider.Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) != 0),
        "saved" to Recorder.saved,
        "playing" to Recordings.playing,
        "canShare" to (android.os.Build.VERSION.SDK_INT >= 29))

    private fun configureRecorder(flutterEngine: FlutterEngine) {
        Recorder.attach(applicationContext)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fretty/recorder")
        val tell = { channel.invokeMethod("state", recorderState()) }
        Recorder.onState = tell
        Recordings.onPlaying = tell
        Recorder.onLevel = { level, ms ->
            channel.invokeMethod("level", mapOf("level" to level, "ms" to ms))
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> {}
                "arm" -> Recorder.arm()
                "close" -> Recorder.close()
                "record" -> Recorder.record()
                "stop" -> Recorder.stop()
                "label" -> Recorder.label = call.arguments as? String ?: "Guitar"
                "play" -> Recordings.play(applicationContext, call.arguments as String)
                "stopPlaying" -> Recordings.stopPlaying()
                "share" -> Recordings.share(this, call.arguments as String)
                "delete" -> Recordings.delete(applicationContext, call.arguments as String)
                "bluetoothSettings" ->
                    startActivity(Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS))
                "toBack" -> moveTaskToBack(true)
                "tone" -> {
                    result.success(TestTone.start(applicationContext))
                    return@setMethodCallHandler
                }
                "toneOff" -> TestTone.stop(applicationContext)
                "listen" -> {
                    Recorder.listen(call.arguments as Int) { result.success(it) }
                    return@setMethodCallHandler
                }
                "developerSettings" -> openFirst(
                    android.provider.Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS,
                    android.provider.Settings.ACTION_SETTINGS)
                "aboutPhone" -> openFirst(
                    android.provider.Settings.ACTION_DEVICE_INFO_SETTINGS,
                    android.provider.Settings.ACTION_SETTINGS)
                "chooseOutput" -> chooseOutput()
                "list" -> {
                    Recordings.list(applicationContext) { result.success(it) }
                    return@setMethodCallHandler
                }
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            result.success(recorderState())
        }
    }

    private fun openFirst(vararg actions: String) {
        for (a in actions) {
            try {
                startActivity(Intent(a))
                return
            } catch (e: Exception) {
                // this phone names the page differently, try the next
            }
        }
    }

    /** Android's own list of speakers, or the Bluetooth page on older phones. */
    private fun chooseOutput() {
        val shown = android.os.Build.VERSION.SDK_INT >= 34 && try {
            android.media.MediaRouter2.getInstance(this).showSystemOutputSwitcher()
        } catch (e: Exception) {
            false
        }
        if (!shown) openFirst(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // the recorder goes on without the screen
        Recorder.onState = null
        Recorder.onLevel = null
        Recordings.onPlaying = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    fun configureFileSaveAPI(@NonNull flutterEngine: FlutterEngine)
    {
        MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "com.msvcode.filesaver/files")
        .setMethodCallHandler { call, result ->
            // Note: this method is invoked on the main thread.
            if (call.method == "saveFile") {
                _result = result
                saveByteArray = call.argument<Boolean?>("byteArray") ?: false;
                if (saveByteArray)
                    _dataBa =call.argument<ByteArray>("data")
                else
                    _data = call.argument<String>("data") ?: "";
                var mime:String? = call.argument<String?>("mime");
                var name:String? = call.argument<String?>("name");
                if (mime!=null && name!=null)
                    createFile(mime, name)
            } else if (call.method == "openFile") {
                _result = result
                var mime:String? = call.argument<String?>("mime");
                var byteArray:Boolean? = call.argument<Boolean?>("byte_array");
                if (mime!=null)
                    openFile(mime, byteArray)
            } else {
                result.notImplemented()
            }
        }
    }

    private fun createFile(mimeType: String, fileName: String) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            // Filter to only show results that can be "opened", such as
            // a file (as opposed to a list of contacts or timezones).
            addCategory(Intent.CATEGORY_OPENABLE)

            // Create a file with the requested MIME type.
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, fileName)
        }

        startActivityForResult(intent, WRITE_REQUEST_CODE)
    }

    //replace with ACTION_GET_CONTENT for just a temporary access
    //the other is ACTION_OPEN_DOCUMENT
    private fun openFile(mimeType: String, byteArray: Boolean?) {
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            // Filter to only show results that can be "opened", such as
            // a file (as opposed to a list of contacts or timezones).
            addCategory(Intent.CATEGORY_OPENABLE)

            // Create a file with the requested MIME type.
            type = mimeType
        }
        if (byteArray != null && byteArray == true)
            startActivityForResult(intent, OPEN_REQUEST_CODE_BYTEARRAY)
        else
            startActivityForResult(intent, OPEN_REQUEST_CODE)
    }

  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    super.onActivityResult(requestCode, resultCode, data)
    
    // Check which request we're responding to
    if (requestCode == WRITE_REQUEST_CODE) {
        // Make sure the request was successful
        if (resultCode == Activity.RESULT_OK) {
          if (data != null && data.getData() != null) {
            //now write the data
            writeInFile(data.getData() as Uri) //data.getData() is Uri
          } else {
            _result?.error("NO DATA", "No data", null)
          }
        } else {
          _result?.error("CANCELED", "User cancelled", null)
        }
    }
    else if (requestCode == OPEN_REQUEST_CODE || 
        requestCode == OPEN_REQUEST_CODE_BYTEARRAY) {
        if (resultCode == Activity.RESULT_OK) {
            if (data != null && data.getData() != null) {
                //now write the data
                if (requestCode == OPEN_REQUEST_CODE)
                    readFile(data.getData() as Uri, false)
                else
                    readFile(data.getData() as Uri, true)
            }else {
                _result?.error("NO DATA", "No data", null)
            }
        } else {
            _result?.error("CANCELED", "User cancelled", null)
        }
    }
  }

  private fun writeInFile(uri: Uri) {
    val outputStream: OutputStream?
    try {
      outputStream = getContentResolver().openOutputStream(uri);
      if (outputStream!=null) {
        if (saveByteArray && _dataBa!=null) {
            outputStream.write(_dataBa);
            outputStream.close();
        }
        else {
            outputStream.write(_data.toByteArray(Charsets.UTF_8));
            outputStream.close();
        }
            
        _result?.success("SUCCESS");
        }
        else
            _result?.error("ERROR", "writeInFile: Output stream is null", null)
    } catch (e:Exception){
        _result?.error("ERROR", "Unable to write. Exception: $e", null)
        e.printStackTrace()
    }
  }

  private fun readFile(uri: Uri, dataArray: Boolean) {
      val inputStream: InputStream?
      val inputStreamReader: InputStreamReader
      try {
            inputStream = getContentResolver().openInputStream(uri)
            inputStreamReader = InputStreamReader(inputStream)
            if (!dataArray) {
                val br = BufferedReader(inputStreamReader)
                val fileContent = br.use { inputStreamReader.readText() }
                br.close()
                _result?.success(fileContent)
            }
            else {
                if (inputStream!=null) {
                    val array = inputStream.readBytes();
                    inputStream.close();
                    _result?.success(array)
                }
            }
      } catch (e:Exception){
      _result?.error("ERROR", "Unable to read", null)
    }
  }
}
