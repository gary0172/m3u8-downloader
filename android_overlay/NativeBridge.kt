package com.gary.m3u8_downloader

import android.app.DownloadManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import kotlin.concurrent.thread

/**
 * Flutter <-> 原生 的橋接。只依賴 application context，
 * 所以即使 Activity 被關掉（從最近工作清單滑掉），背景下載仍可呼叫。
 */
object NativeBridge {
    private val main = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine, ctx: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "m3u8dl/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getIncoming" -> {
                        result.success(MainActivity.incoming)
                        MainActivity.incoming = null
                    }

                    "pickFolder" -> {
                        val a = MainActivity.current
                        if (a == null) result.error("NO_ACTIVITY", "畫面尚未就緒", null)
                        else a.pickFolder(result)
                    }

                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url == null) {
                            result.error("BAD_ARGS", "缺少網址", null)
                        } else {
                            try {
                                ctx.startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse(url))
                                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("OPEN_FAILED", "無法開啟連結：${e.message}", null)
                            }
                        }
                    }

                    "openRapidgator" -> {
                        val url = call.argument<String>("url")
                        if (url == null) {
                            result.error("BAD_ARGS", "缺少網址", null)
                        } else {
                            try {
                                // 由目前畫面開啟（同一個 task），關閉後才會回到主畫面
                                val a = MainActivity.current
                                val i = Intent(a ?: ctx, RapidgatorActivity::class.java)
                                    .putExtra("url", url)
                                if (a == null) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                (a ?: ctx).startActivity(i)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("OPEN_FAILED", "無法開啟頁面：${e.message}", null)
                            }
                        }
                    }

                    "listDownloads" -> result.success(listDownloads(ctx))

                    "removeDownload" -> {
                        val id = call.argument<Number>("id")?.toLong()
                        if (id != null) downloadManager(ctx).remove(id)
                        result.success(null)
                    }

                    "startService" -> {
                        try {
                            DownloadService.start(
                                ctx,
                                call.argument<String>("title") ?: "下載中",
                                call.argument<String>("text") ?: "",
                                call.argument<Int>("progress") ?: -1,
                                call.argument<String>("detail") ?: ""
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SERVICE_FAILED", "無法啟動背景下載：${e.message}", null)
                        }
                    }

                    "updateService" -> {
                        DownloadService.update(
                            ctx,
                            call.argument<String>("title") ?: "下載中",
                            call.argument<String>("text") ?: "",
                            call.argument<Int>("progress") ?: -1,
                            call.argument<String>("detail") ?: ""
                        )
                        result.success(null)
                    }

                    "stopService" -> {
                        DownloadService.stop(ctx)
                        result.success(null)
                        // 沒有畫面且已無下載時，釋放常駐的 Flutter engine
                        main.postDelayed({
                            if (MainActivity.current == null && !DownloadService.running) {
                                MainActivity.destroyEngine()
                            }
                        }, 2000)
                    }

                    "notifyDone" -> {
                        DownloadService.notifyDone(
                            ctx,
                            call.argument<String>("title") ?: "",
                            call.argument<String>("text") ?: ""
                        )
                        result.success(null)
                    }

                    "requestNotificationPermission" -> {
                        MainActivity.current?.askNotification()
                        result.success(null)
                    }

                    "requestIgnoreBattery" -> {
                        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
                        if (pm.isIgnoringBatteryOptimizations(ctx.packageName)) {
                            result.success(true)
                        } else {
                            try {
                                ctx.startActivity(
                                    Intent(
                                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                        Uri.parse("package:${ctx.packageName}")
                                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                                result.success(false)
                            } catch (e: Exception) {
                                result.error("BATTERY_FAILED", "無法開啟設定：${e.message}", null)
                            }
                        }
                    }

                    "remuxToMp4" -> {
                        val src = call.argument<String>("src")
                        val dst = call.argument<String>("dst")
                        if (src == null || dst == null) {
                            result.error("BAD_ARGS", "缺少參數", null)
                        } else {
                            thread {
                                try {
                                    Remuxer.remux(src, dst)
                                    main.post { result.success(true) }
                                } catch (e: Throwable) {
                                    main.post {
                                        result.error("REMUX_FAILED", e.message ?: e.javaClass.simpleName, null)
                                    }
                                }
                            }
                        }
                    }

                    "saveToDownloads" -> {
                        val path = call.argument<String>("path")
                        val name = call.argument<String>("name")
                        val mime = call.argument<String>("mime") ?: "video/mp2t"
                        val tree = call.argument<String>("treeUri")
                        if (path == null || name == null) {
                            result.error("BAD_ARGS", "缺少參數", null)
                        } else {
                            thread {
                                try {
                                    val shown = if (tree != null) {
                                        saveToTree(ctx, File(path), Uri.parse(tree), name, mime)
                                    } else {
                                        saveToDownloads(ctx, File(path), name, mime)
                                    }
                                    main.post { result.success(shown) }
                                } catch (e: Exception) {
                                    val hint = if (tree != null) "（可到設定重新選擇資料夾）" else ""
                                    main.post {
                                        result.error("SAVE_FAILED", "儲存失敗：${e.message}$hint", null)
                                    }
                                }
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun downloadManager(ctx: Context) =
        ctx.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    /** 本 App 透過 DownloadManager 建立的下載，最新在前 */
    private fun listDownloads(ctx: Context): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        downloadManager(ctx).query(DownloadManager.Query())?.use { c ->
            fun col(name: String) = c.getColumnIndexOrThrow(name)
            while (c.moveToNext()) {
                val status = when (c.getInt(col(DownloadManager.COLUMN_STATUS))) {
                    DownloadManager.STATUS_SUCCESSFUL -> "done"
                    DownloadManager.STATUS_FAILED -> "failed"
                    DownloadManager.STATUS_PAUSED -> "paused"
                    DownloadManager.STATUS_PENDING -> "pending"
                    else -> "running"
                }
                out.add(
                    mapOf(
                        "id" to c.getLong(col(DownloadManager.COLUMN_ID)),
                        "title" to (c.getString(col(DownloadManager.COLUMN_TITLE)) ?: ""),
                        "status" to status,
                        "reason" to c.getInt(col(DownloadManager.COLUMN_REASON)),
                        "done" to c.getLong(col(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)),
                        "total" to c.getLong(col(DownloadManager.COLUMN_TOTAL_SIZE_BYTES))
                    )
                )
            }
        }
        return out.sortedByDescending { it["id"] as Long }
    }

    /** 存到使用者用 SAF 選的資料夾，回傳實際建立的檔名 */
    private fun saveToTree(ctx: Context, src: File, tree: Uri, name: String, mime: String): String {
        val parent = DocumentsContract.buildDocumentUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree)
        )
        val doc = DocumentsContract.createDocument(ctx.contentResolver, parent, mime, name)
            ?: throw IllegalStateException("無法在選定資料夾建立檔案")
        ctx.contentResolver.openOutputStream(doc)!!.use { out ->
            FileInputStream(src).use { it.copyTo(out, 1 shl 16) }
        }
        return name
    }

    private fun saveToDownloads(ctx: Context, src: File, name: String, mime: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/M3U8")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = ctx.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("無法建立檔案")
            resolver.openOutputStream(uri)!!.use { out ->
                FileInputStream(src).use { it.copyTo(out, 1 shl 16) }
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } else {
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "M3U8"
            )
            dir.mkdirs()
            src.copyTo(File(dir, name), overwrite = true)
        }
        return "Download/M3U8/$name"
    }
}
