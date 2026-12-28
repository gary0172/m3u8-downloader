package com.gary.m3u8_downloader

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.URLUtil
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast

/**
 * Rapidgator 免費下載：在 WebView 開啟檔案頁面，倒數與 CAPTCHA 由使用者本人操作；
 * 網站給出實際檔案連結時，攔截下來交給系統 DownloadManager 於背景下載。
 */
class RapidgatorActivity : Activity() {
    companion object {
        private const val ASK_STORAGE = 4444
        private val HOSTS = listOf("rapidgator.net", "rapidgator.asia", "rg.to")

        fun isRapidgator(host: String?): Boolean {
            val h = host?.lowercase() ?: return false
            return HOSTS.any { h == it || h.endsWith(".$it") }
        }
    }

    private lateinit var web: WebView
    private lateinit var progress: ProgressBar

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.getStringExtra("url")
        if (url == null || !isRapidgator(Uri.parse(url).host)) {
            finish()
            return
        }

        val bar = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        bar.addView(button("關閉") { finish() })
        bar.addView(button("上一頁") { if (web.canGoBack()) web.goBack() })
        bar.addView(button("重新整理") { web.reload() })

        val hint = TextView(this).apply {
            text = "請選擇免費下載、等待倒數並完成 CAPTCHA；出現下載按鈕後點它，App 會接手下載。"
            val p = (8 * resources.displayMetrics.density).toInt()
            setPadding(p, 0, p, p)
        }
        progress = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal)
        web = WebView(this)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true // 避開狀態列與導覽列
        }
        root.addView(bar)
        root.addView(hint)
        root.addView(progress)
        root.addView(
            web,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
        )
        setContentView(root)

        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            useWideViewPort = true
            loadWithOverviewMode = true
            builtInZoomControls = true
            displayZoomControls = false
            // 開啟多視窗但不實作 onCreateWindow：廣告彈出視窗會直接被擋掉
            setSupportMultipleWindows(true)
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true) // CAPTCHA 需要

        web.webViewClient = object : WebViewClient() {
            // 擋掉 intent:// market:// 等廣告跳轉
            override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest): Boolean {
                val s = r.url.scheme?.lowercase()
                return s != "http" && s != "https"
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(v: WebView, p: Int) {
                progress.progress = p
                progress.visibility = if (p >= 100) View.INVISIBLE else View.VISIBLE
            }
        }
        web.setDownloadListener { dlUrl, ua, disposition, mime, _ ->
            onDownload(dlUrl, ua, disposition, mime)
        }

        // Android 9 以下寫入公用 Download 資料夾需要權限
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), ASK_STORAGE)
        }
        web.loadUrl(url)
    }

    private fun button(label: String, action: () -> Unit) = Button(this).apply {
        text = label
        setOnClickListener { action() }
        layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
    }

    private fun onDownload(url: String, ua: String?, disposition: String?, mime: String?) {
        val uri = Uri.parse(url)
        if (uri.scheme != "http" && uri.scheme != "https") return
        val name = fileName(url, disposition, mime)
        // 廣告常會偷塞下載（例如 APK），非 Rapidgator 主機或 APK 檔一律先詢問
        if (isRapidgator(uri.host) && !name.lowercase().endsWith(".apk")) {
            enqueue(uri, name, ua, mime)
        } else {
            AlertDialog.Builder(this)
                .setTitle("確認下載")
                .setMessage("檔名：$name\n來源：${uri.host}\n\n若這不是你要的檔案（可能是廣告），請按取消。")
                .setNegativeButton("取消", null)
                .setPositiveButton("下載") { _, _ -> enqueue(uri, name, ua, mime) }
                .show()
        }
    }

    private fun fileName(url: String, disposition: String?, mime: String?): String {
        val d = disposition ?: ""
        val utf8 = Regex("filename\\*\\s*=\\s*[Uu][Tt][Ff]-8''([^;]+)").find(d)?.groupValues?.get(1)
        val plain = Regex("filename\\s*=\\s*\"([^\"]+)\"|filename\\s*=\\s*([^;\"]+)").find(d)
            ?.let { m -> m.groupValues[1].ifEmpty { m.groupValues[2] } }
        val raw = utf8?.let { Uri.decode(it) } ?: plain ?: URLUtil.guessFileName(url, disposition, mime)
        val safe = raw.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]+"), "_").trim().trim('.')
        return safe.takeLast(150).ifEmpty { "rapidgator_${System.currentTimeMillis()}" }
    }

    private fun enqueue(uri: Uri, name: String, ua: String?, mime: String?) {
        try {
            val req = DownloadManager.Request(uri)
                .setTitle(name)
                .setDescription("Rapidgator")
                .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, "M3U8/$name")
            if (!mime.isNullOrEmpty()) req.setMimeType(mime)
            // 帶上瀏覽器的 Cookie / UA / Referer，讓伺服器認得是同一個工作階段
            CookieManager.getInstance().getCookie(uri.toString())?.let { req.addRequestHeader("Cookie", it) }
            if (!ua.isNullOrEmpty()) req.addRequestHeader("User-Agent", ua)
            web.url?.let { req.addRequestHeader("Referer", it) }
            (getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager).enqueue(req)
            Toast.makeText(this, "已開始下載：$name", Toast.LENGTH_LONG).show()
            finish()
        } catch (e: Exception) {
            Toast.makeText(this, "無法開始下載：${e.message}", Toast.LENGTH_LONG).show()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (web.canGoBack()) web.goBack() else finish()
    }

    override fun onDestroy() {
        if (::web.isInitialized) {
            (web.parent as? ViewGroup)?.removeView(web)
            web.destroy()
        }
        super.onDestroy()
    }
}
