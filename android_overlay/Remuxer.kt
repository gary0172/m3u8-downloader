package com.gary.m3u8_downloader

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer

/**
 * 把 MPEG-TS 重新封裝成 MP4（只換容器、不重新編碼，畫質不變）。
 * MP4 會寫入關鍵影格索引（stss），播放器快轉時會對齊關鍵影格，
 * 不會再出現灰色 / 馬賽克畫面。
 */
object Remuxer {
    private const val BUF_SIZE = 8 shl 20 // 8 MB，足以容納 4K 的單一影格

    fun remux(src: String, dst: String) {
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var started = false
        try {
            extractor.setDataSource(src)
            val mx = MediaMuxer(dst, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = mx

            val trackMap = HashMap<Int, Int>()
            var hasVideo = false
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                val isVideo = mime.startsWith("video/")
                if (!isVideo && !mime.startsWith("audio/")) continue // 略過字幕 / metadata
                // 任一影音軌無法放進 MP4 就丟例外，交由上層改存 TS，避免默默遺失聲音
                trackMap[i] = try {
                    mx.addTrack(f)
                } catch (e: Exception) {
                    throw IllegalStateException("不支援的編碼：$mime")
                }
                extractor.selectTrack(i)
                if (isVideo) hasVideo = true
            }
            if (!hasVideo) throw IllegalStateException("找不到影像軌")

            mx.start()
            started = true

            val buf = ByteBuffer.allocateDirect(BUF_SIZE)
            val info = MediaCodec.BufferInfo()
            // 處理 EXT-X-DISCONTINUITY（例如插播廣告）造成的時間軸倒退：每軌各自補償
            val lastPts = HashMap<Int, Long>()
            val offset = HashMap<Int, Long>()

            while (true) {
                val track = extractor.sampleTrackIndex
                if (track < 0) break
                val out = trackMap[track]
                if (out == null) {
                    extractor.advance()
                    continue
                }
                buf.clear()
                val size = extractor.readSampleData(buf, 0)
                if (size < 0) break

                val raw = extractor.sampleTime
                var pts = raw + (offset[track] ?: 0L)
                val last = lastPts[track]
                // 倒退超過 1 秒才視為不連續（B-frame 的小幅亂序不處理）
                if (last != null && pts < last - 1_000_000L) {
                    val add = last - pts + 33_000L
                    offset[track] = (offset[track] ?: 0L) + add
                    pts += add
                }
                if (last == null || pts > last) lastPts[track] = pts

                info.offset = 0
                info.size = size
                info.presentationTimeUs = pts
                info.flags =
                    if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
                        MediaCodec.BUFFER_FLAG_KEY_FRAME
                    else 0
                mx.writeSampleData(out, buf, info)
                extractor.advance()
            }
            mx.stop()
            started = false
        } catch (e: Exception) {
            File(dst).delete()
            throw e
        } finally {
            try {
                if (started) muxer?.stop()
            } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
            extractor.release()
        }
    }
}
