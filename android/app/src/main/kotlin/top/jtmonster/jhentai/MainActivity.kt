package top.jtmonster.jhentai

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.EventChannel.EventSink
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterFragmentActivity() {
    private var interceptVolumeEvent = false
    private lateinit var volumeMethodChannel: MethodChannel
    private lateinit var importMethodChannel: MethodChannel
    private lateinit var menuMethodChannel: MethodChannel
    private var pendingImportJson: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        GeneratedPluginRegistrant.registerWith(flutterEngine)

        volumeMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "top.jtmonster.jhentai.volume.event.intercept"
        )

        menuMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "top.jtmonster.jhentai.remote"
        )

        importMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "top.jtmonster.jhentai.external_import"
        )

        importMethodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPendingImport" -> {
                    val json = pendingImportJson
                    pendingImportJson = null
                    result.success(json)
                }
                "copyUri" -> {
                    val uriStr = call.argument<String>("uri")
                    val dest = call.argument<String>("dest")
                    if (uriStr == null || dest == null) {
                        result.error("bad_args", "uri/dest missing", null)
                    } else {
                        try {
                            contentResolver.openInputStream(Uri.parse(uriStr))?.use { input ->
                                FileOutputStream(File(dest)).use { output -> input.copyTo(output) }
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("copy_failed", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        volumeMethodChannel.setMethodCallHandler { call, result ->
            if (call.method == "set") {
                val value = call.arguments<Boolean>()
                if (value != null) {
                    interceptVolumeEvent = value
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Disable the Android splash screen fade out animation to avoid
            // a flicker before the similar frame is drawn in Flutter.
            splashScreen.setOnExitAnimationListener { splashScreenView -> splashScreenView.remove() }
        }

        super.onCreate(savedInstanceState)
        handleImportIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleImportIntent(intent)
    }

    /** External comic import: see docs/external-import.md */
    private fun handleImportIntent(intent: Intent?) {
        if (intent == null) return
        val isImport = intent.type == "application/vnd.jhentai.comic+json" ||
            intent.action == "top.jtmonster.jhentai.action.IMPORT_COMIC"
        if (!isImport) return

        val json: String? = when {
            intent.hasExtra("json") -> intent.getStringExtra("json")
            intent.data != null -> try {
                contentResolver.openInputStream(intent.data!!)?.bufferedReader()?.use { it.readText() }
            } catch (e: Exception) {
                null
            }
            else -> intent.getStringExtra(Intent.EXTRA_TEXT)
        }
        if (json.isNullOrEmpty()) return

        pendingImportJson = json
        try {
            importMethodChannel.invokeMethod("onManifest", json)
            pendingImportJson = null
        } catch (_: Exception) {
            // Flutter engine not ready yet: Dart will pick it up via getPendingImport.
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // TV remote MENU / SETTINGS keys: toggle the drawer. Intercepted here
        // because some boxes consume KEYCODE_MENU before Flutter gets it.
        if (event.action == KeyEvent.ACTION_DOWN &&
            (event.keyCode == KeyEvent.KEYCODE_MENU || event.keyCode == KeyEvent.KEYCODE_SETTINGS)
        ) {
            if (::menuMethodChannel.isInitialized) {
                try {
                    menuMethodChannel.invokeMethod("onMenuKey", null)
                } catch (_: Exception) {
                }
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (interceptVolumeEvent && (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)) {
            volumeMethodChannel.invokeMethod(
                "event",
                if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) 1 else -1
            )
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (interceptVolumeEvent && (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)) {
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun onDestroy() {
        volumeMethodChannel.setMethodCallHandler(null)
        super.onDestroy()
    }
}
