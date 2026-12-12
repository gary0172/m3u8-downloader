package com.gary.m3u8_downloader

import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant

/**
 * 使用「快取的 Flutter engine」：Activity 被關掉（鎖屏、切 App、滑掉最近工作）後，
 * Dart 端的下載仍由前景服務維持行程存活而繼續執行；再次開啟 App 會接回同一個畫面狀態。
 */
class MainActivity : FlutterActivity() {
    companion object {
        const val ENGINE_ID = "m3u8dl_engine"
        const val PICK_FOLDER = 4242
        const val ASK_NOTIFICATION = 4343

        var current: MainActivity? = null
        var sharedText: String? = null
        var pendingPick: MethodChannel.Result? = null

        fun destroyEngine() {
            val cache = FlutterEngineCache.getInstance()
            cache.get(ENGINE_ID)?.destroy()
            cache.remove(ENGINE_ID)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        current = this
        val cache = FlutterEngineCache.getInstance()
        if (cache.get(ENGINE_ID) == null) {
            val engine = FlutterEngine(applicationContext)
            GeneratedPluginRegistrant.registerWith(engine)
            NativeBridge.register(engine, applicationContext)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            cache.put(ENGINE_ID, engine)
        }
        super.onCreate(savedInstanceState)
        captureShared(intent)
    }

    override fun getCachedEngineId(): String? = ENGINE_ID

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        captureShared(intent)
    }

    override fun onDestroy() {
        if (current === this) current = null
        val finishing = isFinishing
        super.onDestroy()
        // 使用者真的離開、且沒有進行中的下載 -> 釋放 engine
        if (finishing && !DownloadService.running) destroyEngine()
    }

    private fun captureShared(i: Intent?) {
        if (i == null) return
        if (i.action == Intent.ACTION_SEND && i.type == "text/plain") {
            sharedText = i.getStringExtra(Intent.EXTRA_TEXT)
        } else if (i.action == Intent.ACTION_VIEW) {
            sharedText = i.dataString
        }
    }

    fun pickFolder(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "已有選擇視窗開啟", null)
            return
        }
        pendingPick = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        startActivityForResult(i, PICK_FOLDER)
    }

    fun askNotification() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), ASK_NOTIFICATION)
        }
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == PICK_FOLDER) {
            val r = pendingPick
            pendingPick = null
            val uri = data?.data
            if (resultCode == RESULT_OK && uri != null) {
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                    r?.success(uri.toString())
                } catch (e: Exception) {
                    r?.error("PICK_FAILED", "無法取得資料夾權限：${e.message}", null)
                }
            } else {
                r?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
