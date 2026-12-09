package com.dsh.dshchat

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.provider.MediaStore
import androidx.core.content.FileProvider
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * 文件页（md / 视频 / 音频）的「保存 / 分享」：都在**系统侧**落盘，
 * 不把整份媒体读进 Dart 内存（音频几百 KB，视频几十 MB）。
 *
 * - [saveBytes]：把已在内存里的字节写进系统「下载」目录（API 29+ MediaStore）。
 * - [saveUrl]：交给系统下载管理器把远程 URL 下到「下载」目录，
 *   支持鉴权请求头；进度走系统通知，应用进程不需要常驻。
 * - [shareUrl]：原生流式下载到应用缓存，再 FileProvider + 系统分享面板。
 *   在大文件上也只占磁盘不占内存；下载在后台线程，完成后回主线程回调。
 *
 * 与 PlatformFile.kt 的分工：那边是「字节已在内存」的打开/分享，
 * 这边是「保存到本机」与「远程 URL 流式分享」。
 */
object PlatformMedia {

    /** 保存到系统下载目录。API < 29 不提供（旧机暂不支持，返回 false）。 */
    fun saveBytes(
        context: Context,
        name: String,
        mime: String?,
        bytes: ByteArray,
    ): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        return try {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName(name))
                put(
                    MediaStore.Downloads.MIME_TYPE,
                    mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream",
                )
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return false
            val written = resolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                true
            } ?: false
            if (!written) {
                resolver.delete(uri, null, null)
                return false
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            true
        } catch (e: Exception) {
            Log.w("DshPlatformMedia", "saveBytes failed: ${e.message}")
            false
        }
    }

    /**
     * 把远程 [url] 流式保存到系统「下载」目录（MediaStore.Downloads）。
     *
     * 不用系统 DownloadManager：部分 ROM（实测 华为 JEF-AN20，EMUI）没有
     * download 服务，`getSystemService(DOWNLOAD_SERVICE)` 直接返回 null。
     * 这里自己开后台线程、边下边写 MediaStore，几十 MB 也不占内存；
     * 完成后在主线程回调 [onDone]。
     */
    fun saveUrl(
        activity: Activity,
        name: String,
        mime: String?,
        url: String,
        headers: Map<String, String>?,
        onDone: (Boolean) -> Unit,
    ) {
        val app = activity.applicationContext
        val main = Handler(Looper.getMainLooper())
        if (Build.VERSION.SDK_INT < 29) {
            main.post { onDone(false) }
            return
        }
        Thread {
            var ok = false
            var uri: Uri? = null
            try {
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, safeName(name))
                    put(
                        MediaStore.Downloads.MIME_TYPE,
                        mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream",
                    )
                    put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                val resolver = app.contentResolver
                uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                val target = uri
                if (target == null) {
                    main.post { onDone(false) }
                    return@Thread
                }
                val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    headers?.forEach { (k, v) -> setRequestProperty(k, v) }
                    connectTimeout = 15_000
                    readTimeout = 300_000
                    instanceFollowRedirects = true
                }
                conn.inputStream.use { input ->
                    resolver.openOutputStream(target)?.use { out ->
                        input.copyTo(out, 64 * 1024)
                    } ?: throw IllegalStateException("no output stream")
                }
                conn.disconnect()
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(target, values, null, null)
                ok = true
            } catch (e: Exception) {
                Log.w("DshPlatformMedia", "saveUrl failed: ${e.message}")
                uri?.let { u -> runCatching { app.contentResolver.delete(u, null, null) } }
            }
            main.post { onDone(ok) }
        }.start()
    }

    /** 流式下载到缓存后拉起系统分享面板；完成后在主线程回调 [onDone]。 */
    fun shareUrl(
        activity: Activity,
        name: String,
        mime: String?,
        url: String,
        headers: Map<String, String>?,
        onDone: (Boolean) -> Unit,
    ) {
        val app = activity.applicationContext
        val main = Handler(Looper.getMainLooper())
        Thread {
            var ok = false
            try {
                val dir = File(app.cacheDir, "share").apply { mkdirs() }
                val file = File(dir, safeName(name))
                val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    headers?.forEach { (k, v) -> setRequestProperty(k, v) }
                    connectTimeout = 15_000
                    readTimeout = 120_000
                    instanceFollowRedirects = true
                }
                conn.inputStream.use { input ->
                    file.outputStream().use { out -> input.copyTo(out, 64 * 1024) }
                }
                conn.disconnect()
                val uri = FileProvider.getUriForFile(
                    activity,
                    "${activity.packageName}.fileprovider",
                    file,
                )
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = mime?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                main.post {
                    try {
                        activity.startActivity(
                            Intent.createChooser(send, "分享文件")
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        onDone(true)
                    } catch (e: Exception) {
                        onDone(false)
                    }
                }
                return@Thread
            } catch (e: Exception) {
                Log.w("DshPlatformMedia", "shareUrl failed: ${e.message}")
                ok = false
            }
            main.post { onDone(ok) }
        }.start()
    }

    /** 文件名只留最后一段并做字符白名单，避免路径穿越与非法字符。 */
    private fun safeName(name: String): String =
        name.substringAfterLast('/')
            .replace(Regex("[^A-Za-z0-9._\\-\\u4e00-\\u9fa5]"), "_")
            .ifBlank { "file" }
}
