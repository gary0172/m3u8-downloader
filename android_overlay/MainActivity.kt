package com.gary.m3u8_downloader

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val channelName = "m3u8dl/native"
    private val pickFolderCode = 4242
    private var sharedText: String? = null
    private var pendingPick: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureShared(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        captureShared(intent)
    }

    private fun captureShared(i: Intent?) {
        if (i == null) return
        if (i.action == Intent.ACTION_SEND && i.type == "text/plain") {
            sharedText = i.getStringExtra(Intent.EXTRA_TEXT)
        } else if (i.action == Intent.ACTION_VIEW) {
            sharedText = i.dataString
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == pickFolderCode) {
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
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSharedText" -> {
                        result.success(sharedText)
                        sharedText = null
                    }
                    "pickFolder" -> {
                        if (pendingPick != null) {
                            result.error("BUSY", "已有選擇視窗開啟", null)
                        } else {
                            pendingPick = result
                            val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                        Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                                )
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(i, pickFolderCode)
                        }
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url == null) {
                            result.error("BAD_ARGS", "缺少網址", null)
                        } else {
                            try {
                                startActivity(
                                    Intent(Intent.ACTION_VIEW, Uri.parse(url))
                                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("OPEN_FAILED", "無法開啟連結：${e.message}", null)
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
                                        saveToTree(File(path), Uri.parse(tree), name, mime)
                                    } else {
                                        saveToDownloads(File(path), name, mime)
                                    }
                                    runOnUiThread { result.success(shown) }
                                } catch (e: Exception) {
                                    val hint = if (tree != null) "（可到設定重新選擇資料夾）" else ""
                                    runOnUiThread {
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

    /** 存到使用者用 SAF 選的資料夾，回傳實際建立的檔名 */
    private fun saveToTree(src: File, tree: Uri, name: String, mime: String): String {
        val parent = DocumentsContract.buildDocumentUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree)
        )
        val doc = DocumentsContract.createDocument(contentResolver, parent, mime, name)
            ?: throw IllegalStateException("無法在選定資料夾建立檔案")
        contentResolver.openOutputStream(doc)!!.use { out ->
            FileInputStream(src).use { it.copyTo(out, 1 shl 16) }
        }
        return name
    }

    private fun saveToDownloads(src: File, name: String, mime: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/M3U8")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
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
