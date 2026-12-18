package pl.nitka.filament

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import com.google.zxing.integration.android.IntentIntegrator

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "filament/backup")
            .setMethodCallHandler { call, result ->
                when {
                    call.method == "scan" && pending == null -> {
                        pending = result
                        try {
                            IntentIntegrator(this)
                                .setRequestCode(8214)
                                .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                                .setOrientationLocked(false)
                                .setBeepEnabled(false)
                                .setPrompt("Zeskanuj kod z aplikacji Filament na Windows")
                                .initiateScan()
                        } catch (_: Exception) {
                            pending = null
                            result.error("camera", null, null)
                        }
                    }
                    call.method != "pick" -> result.notImplemented()
                    pending != null -> result.error("busy", null, null)
                    else -> {
                        pending = result
                        try {
                            // Document providers sometimes report JSON as plain text or binary.
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                            startActivityForResult(intent, 8213)
                        } catch (_: Exception) {
                            pending = null
                            result.error("picker", null, null)
                        }
                    }
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 8214) {
            val result = pending
            pending = null
            result?.success(if (resultCode == Activity.RESULT_OK) data?.getStringExtra("SCAN_RESULT") else null)
            return
        }
        if (requestCode != 8213) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        if (uri.scheme != "content") {
            result.error("uri", null, null)
            return
        }
        Thread {
            try {
                val out = ByteArrayOutputStream()
                contentResolver.openInputStream(uri)!!.use { input ->
                    val buffer = ByteArray(32768)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (out.size() + count > 32 * 1024 * 1024) {
                            runOnUiThread { result.error("size", null, null) }
                            return@Thread
                        }
                        out.write(buffer, 0, count)
                    }
                }
                val bytes = out.toByteArray()
                runOnUiThread { result.success(bytes) }
            } catch (_: Exception) {
                runOnUiThread { result.error("read", null, null) }
            }
        }.start()
    }
}
