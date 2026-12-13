package com.gary.m3u8_downloader

import android.content.Intent
import android.os.Bundle
import org.json.JSONObject

/**
 * 解析其他 App 傳進來的 Intent：網址、標題、Referer / Cookie / User-Agent 等標頭，
 * 並保留完整原始內容（action / type / data / extras）給「接收紀錄」除錯用。
 */
object IntentParser {
    private val urlRe = Regex("https?://[^\\s<>\"']+")

    fun parse(i: Intent, from: String?): Map<String, Any?>? {
        val extras: Bundle? = try { i.extras } catch (_: Exception) { null }
        val hasExtras = extras != null && !extras.isEmpty
        // 一般從桌面圖示開啟（MAIN、無資料、無 extras）不需要處理
        if (i.action == Intent.ACTION_MAIN && i.data == null && !hasExtras) return null

        val raw = LinkedHashMap<String, String>()
        val headers = LinkedHashMap<String, String>()
        var url: String? = i.dataString?.takeIf { it.startsWith("http") }
        var title: String? = null

        if (extras != null) {
            for (k in extras.keySet()) {
                @Suppress("DEPRECATION")
                val v = try { extras.get(k) } catch (_: Exception) { null }
                raw[k] = describe(v).take(2000)
                val lk = k.lowercase()
                val sv = v as? String

                when {
                    v is Bundle -> for (hk in v.keySet()) {
                        @Suppress("DEPRECATION")
                        v.get(hk)?.let { headers[hk] = it.toString() }
                    }
                    lk.contains("header") -> parseHeaders(v, headers)
                    lk.contains("referer") || lk.contains("referrer") ->
                        sv?.let { headers["Referer"] = it }
                    lk.contains("cookie") -> sv?.let { headers["Cookie"] = it }
                    lk == "ua" || lk.contains("user-agent") || lk.contains("useragent") || lk.contains("user_agent") ->
                        sv?.let { headers["User-Agent"] = it }
                    lk.contains("origin") -> sv?.let { headers["Origin"] = it }
                }

                if (title == null && (lk == "title" || lk == "name" || lk.contains("filename") ||
                        lk.contains("file_name") || k == Intent.EXTRA_TITLE || k == Intent.EXTRA_SUBJECT)
                ) {
                    title = sv?.takeIf { it.isNotBlank() && !it.startsWith("http") }
                }
                if (url == null && (lk == "url" || lk.endsWith("_url") || lk.endsWith(".url") ||
                        lk == "uri" || lk == "link" || k == Intent.EXTRA_TEXT)
                ) {
                    url = sv?.let { urlRe.find(it)?.value }
                }
            }
            // 最後手段：從任何字串 extra 找 m3u8 / mpd 網址
            if (url == null) {
                url = raw.values.firstNotNullOfOrNull { s ->
                    urlRe.findAll(s).map { it.value }
                        .firstOrNull { it.contains(".m3u8") || it.contains(".mpd") }
                }
            }
        }

        return mapOf(
            "from" to from,
            "action" to i.action,
            "type" to i.type,
            "data" to i.dataString,
            "component" to i.component?.flattenToShortString(),
            "url" to url,
            "title" to title,
            "headers" to headers,
            "extras" to raw,
        )
    }

    private fun parseHeaders(v: Any?, out: MutableMap<String, String>) {
        when (v) {
            is Array<*> -> addList(v.map { it?.toString() ?: "" }, out)
            is List<*> -> addList(v.map { it?.toString() ?: "" }, out)
            is Map<*, *> -> v.forEach { (a, b) -> if (a != null && b != null) out[a.toString()] = b.toString() }
            is String -> {
                val s = v.trim()
                if (s.startsWith("{")) {
                    try {
                        val j = JSONObject(s)
                        j.keys().forEach { out[it] = j.optString(it) }
                        return
                    } catch (_: Exception) {}
                }
                s.split("\r\n", "\n").forEach { line ->
                    val idx = line.indexOf(':')
                    if (idx > 0) out[line.substring(0, idx).trim()] = line.substring(idx + 1).trim()
                }
            }
        }
    }

    /** 陣列可能是 ["K: V", ...] 或 [K, V, K, V ...]（MX Player 格式） */
    private fun addList(list: List<String>, out: MutableMap<String, String>) {
        if (list.all { it.contains(':') && !it.startsWith("http") }) {
            list.forEach { line ->
                val idx = line.indexOf(':')
                out[line.substring(0, idx).trim()] = line.substring(idx + 1).trim()
            }
        } else {
            var j = 0
            while (j + 1 < list.size) {
                out[list[j]] = list[j + 1]
                j += 2
            }
        }
    }

    private fun describe(v: Any?): String = when (v) {
        null -> "null"
        is Array<*> -> v.joinToString(prefix = "[", postfix = "]") { describe(it) }
        is IntArray -> v.joinToString(prefix = "[", postfix = "]")
        is LongArray -> v.joinToString(prefix = "[", postfix = "]")
        is Bundle -> v.keySet().joinToString(prefix = "{", postfix = "}") { k ->
            @Suppress("DEPRECATION")
            "$k=${describe(v.get(k))}"
        }
        else -> "$v (${v.javaClass.simpleName})"
    }
}
