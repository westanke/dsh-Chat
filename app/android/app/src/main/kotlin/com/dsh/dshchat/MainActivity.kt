package com.dsh.dshchat

import android.Manifest
import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.OpenableColumns
import android.provider.Settings
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    // 系统 TTS（真机反馈 2026-11-04：朗读用系统资源，零第三方依赖）。
    // 惰性初始化；onInit 未就绪前到达的 speak 暂存，就绪后补播。
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeak: String? = null

    // 通知（dsh/notify）：通道回调 + 权限申请回执 + 冷启动时未送达的点击载荷。
    private var notifyChannel: MethodChannel? = null
    private var notifyPermissionResult: MethodChannel.Result? = null
    private var pendingTap: Map<String, String>? = null

    // 语音输入（dsh/speech）：录音 + 麦克风权限回执，实现在 SpeechChannel.kt。
    private var speechChannel: SpeechChannel? = null

    // 手机能力（dshchat/device_tools）：日历/提醒/定位/相册/音乐/健康/闹钟，见 DeviceTools*.kt。
    private var deviceToolsChannel: DeviceToolsChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dsh/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // bridge 校验 clientTimeZone 必须是 IANA Area/Location（IANA_ZONE 正则，
                    // dsh-remote-bridge src/host/bff-schedule.ts:488）；Dart timeZoneName
                    // 在 Android 返回缩写（如 CST）不合规，读原生 ID（如 Asia/Shanghai）。
                    "ianaZone" -> result.success(TimeZone.getDefault().id)
                    "deviceName" -> result.success(deviceDisplayName())
                    else -> result.notImplemented()
                }
            }
        val notify = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dsh/notify")
        notifyChannel = notify
        notify.setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureChannels" -> {
                    NotificationHelper.ensureChannels(this)
                    result.success(null)
                }
                "status" -> result.success(NotificationHelper.status(this))
                "requestPermission" -> {
                    // Android 13+ 才需要运行时权限；已有权限直接回 true。
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(NotificationHelper.canPost(this))
                    } else if (notifyPermissionResult != null) {
                        // 同时只允许一个在途申请（每个分支恰好回一次 result）。
                        result.success(false)
                    } else {
                        notifyPermissionResult = result
                        requestPermissions(
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            notifyPermissionRequest,
                        )
                    }
                }
                "openSettings" -> {
                    NotificationHelper.openSettings(this)
                    result.success(null)
                }
                "show" -> {
                    val args = call.arguments as? Map<*, *>
                    val key = args?.get("key") as? String
                    val title = args?.get("title") as? String
                    val text = args?.get("text") as? String
                    if (key.isNullOrBlank() || title.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        result.success(
                            NotificationHelper.show(
                                this,
                                key,
                                title,
                                text ?: "",
                                args?.get("attention") == true,
                                args?.get("sessionId") as? String,
                            )
                        )
                    }
                }
                "cancel" -> {
                    val args = call.arguments as? Map<*, *>
                    val key = args?.get("key") as? String
                    if (!key.isNullOrBlank()) NotificationHelper.cancel(this, key)
                    result.success(null)
                }
                "cancelAll" -> {
                    NotificationHelper.cancelAll(this)
                    result.success(null)
                }
                "takeLaunchTap" -> {
                    val tap = pendingTap
                    pendingTap = null
                    result.success(tap)
                }
                else -> result.notImplemented()
            }
        }
        // 冷启动：从通知点进来时，把载荷交给 Dart（Dart 侧 takeLaunchTap 取）。
        handleNotifyIntent(intent)
        // iroh 隧道（实验性）：在 App 进程内起（子进程拿不到 Android context，见 IrohBridge.kt）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dsh/iroh")
            .setMethodCallHandler { call, result ->
                IrohBridge.handle(call, result, applicationContext)
            }
        // 比扬云连接（TUN 数据面）：通道注册 + prepare 授权回执，见 BeyondVpnChannel.kt。
        BeyondVpnChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dsh/platform")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> {
                        val text = call.arguments as? String
                        if (text.isNullOrBlank()) {
                            result.success(false)
                        } else if (ttsReady) {
                            result.success(speakNow(text))
                        } else {
                            // onInit 是异步的：暂存待读文本，就绪后补播；
                            // 每个分支恰好调用一次 result（宪法级纪律）。
                            pendingSpeak = text
                            ensureTts()
                            result.success(true)
                        }
                    }
                    "stopSpeak" -> {
                        tts?.stop()
                        pendingSpeak = null
                        result.success(null)
                    }
                    "share" -> {
                        val text = call.arguments as? String
                        if (text.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, text)
                            }
                            val chooser = Intent.createChooser(send, null)
                            val hasTarget = send.resolveActivity(packageManager) != null
                            if (hasTarget) startActivity(chooser)
                            result.success(hasTarget)
                        }
                    }
                    "openUrl" -> {
                        val url = call.arguments as? String
                        if (url.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            val view = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            val hasTarget = view.resolveActivity(packageManager) != null
                            if (hasTarget) startActivity(view)
                            result.success(hasTarget)
                        }
                    }
                    "pickImage" -> {
                        // 系统图片选择器（image/*）；异步回 onActivityResult。
                        // 同时只允许一个在途请求。
                        if (pickImageResult != null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        pickImageResult = result
                        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                            type = "image/*"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            // 部分 DocumentsProvider / 华为图库实现下补临时读授权更稳妥
                            // （华为图库部分实现下补临时读授权更稳妥）。
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        try {
                            startActivityForResult(intent, pickImageRequest)
                        } catch (e: Exception) {
                            pickImageResult = null
                            result.success(null)
                        }
                    }
                    "pickImages" -> {
                        // 多选（2026-12-08）：同一条 ACTION_GET_CONTENT 通路，
                        // EXTRA_ALLOW_MULTIPLE 让选择器允许多选；上限由 Dart 侧
                        // 按剩余空位传下来（limit，缺省 6），这里只用来决定要不要
                        // 开多选并截断多余结果。
                        if (pickImageResult != null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val limit = ((call.arguments as? Map<*, *>)?.get("limit") as? Number)
                            ?.toInt() ?: 6
                        pickImageResult = result
                        pickImagesLimit = limit
                        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                            type = "image/*"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, limit > 1)
                        }
                        try {
                            startActivityForResult(intent, pickImagesRequest)
                        } catch (e: Exception) {
                            pickImageResult = null
                            pickImagesLimit = 0
                            result.success(null)
                        }
                    }
                    "pickFile" -> {
                        // 本地文件选择（契约 A：手机本地文件发送）：SAF
                        // ACTION_OPEN_DOCUMENT + "*/*"，持久读授权；字节落
                        // cacheDir 后回 {path,name,size}。复用独立结果槽，
                        // 不与选图共用，避免两个选择器互相顶掉。
                        if (pickFileResult != null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        pickFileResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            type = "*/*"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        }
                        try {
                            startActivityForResult(intent, pickFileRequest)
                        } catch (e: Exception) {
                            pickFileResult = null
                            result.success(null)
                        }
                    }
                    // iroh sidecar：只把系统解压好的 nativeLibraryDir 报给 Dart 侧。
                    // 可执行文件是 APK 里 jniLibs/arm64-v8a/libiroh_bridge.so，
                    // 靠 useLegacyPackaging=true 解压到这里（745/755，可直接 exec）。
                    "irohBinaryPath" -> {
                        val dir = applicationInfo.nativeLibraryDir
                        val file = java.io.File(dir, "libiroh_bridge.so")
                        result.success(
                            if (file.exists()) mapOf("path" to file.absolutePath) else null,
                        )
                    }
                    "appVersion" -> {
                        // 版本随发版自动同步：Flutter 工具链把 pubspec 的 version
                        // 写进 gradle 的 versionName/versionCode，这里原样上抛，
                        // Dart 侧不再写死字符串（2026-11-15 发版号漂移修复）。
                        val pi = packageManager.getPackageInfo(packageName, 0)
                        result.success(
                            mapOf(
                                "version" to (pi.versionName ?: ""),
                                "code" to pi.longVersionCode
                            )
                        )
                    }
                    "downloadApk" -> {
                        // 系统下载器下载 APK（真机反馈 2026-11-04 第 9 项）。
                        // DownloadManager 是系统服务，不需要任何运行时权限。
                        // 第二轮反馈 C：返回任务 id（-1 = 失败），Dart 侧轮询
                        // downloadStatus 显示进度；完成后 installApk 拉起安装。
                        val args = call.arguments as? Map<*, *>
                        val url = args?.get("url") as? String
                        val name = args?.get("name") as? String
                        if (url.isNullOrBlank() || name.isNullOrBlank()) {
                            result.success(-1L)
                        } else {
                            try {
                                val req = DownloadManager.Request(Uri.parse(url))
                                    .setTitle(name)
                                    .setDescription("DSH Chat 更新包")
                                    .setMimeType(
                                        "application/vnd.android.package-archive")
                                    .setNotificationVisibility(
                                        DownloadManager.Request
                                            .VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                                    .setDestinationInExternalPublicDir(
                                        Environment.DIRECTORY_DOWNLOADS, name)
                                    .setAllowedOverMetered(true)
                                val dm = getSystemService(DOWNLOAD_SERVICE)
                                    as DownloadManager
                                result.success(dm.enqueue(req))
                            } catch (e: Exception) {
                                result.success(-1L)
                            }
                        }
                    }
                    "downloadStatus" -> {
                        // 查询下载任务状态（第二轮反馈 C）：返回
                        // {status, bytes, total}；status 为
                        // STATUS_SUCCESSFUL(8) / STATUS_FAILED(16) / 运行中(1-4)。
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? Number)?.toLong()
                        val dm = getSystemService(DOWNLOAD_SERVICE) as DownloadManager
                        if (id == null || id < 0) {
                            result.success(null)
                        } else {
                            try {
                                val q = DownloadManager.Query().setFilterById(id)
                                dm.query(q)?.use { c ->
                                    if (c.moveToFirst()) {
                                        val si = c.getColumnIndex(
                                            DownloadManager.COLUMN_STATUS)
                                        val bi = c.getColumnIndex(
                                            DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                                        val ti = c.getColumnIndex(
                                            DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                                        result.success(mapOf(
                                            "status" to c.getInt(si),
                                            "bytes" to c.getLong(bi),
                                            "total" to c.getLong(ti)))
                                    } else {
                                        // 任务被系统清理/不存在
                                        result.success(mapOf(
                                            "status" to 16, "bytes" to 0L, "total" to 0L))
                                    }
                                } ?: result.success(mapOf(
                                    "status" to 16, "bytes" to 0L, "total" to 0L))
                            } catch (e: Exception) {
                                result.success(mapOf(
                                    "status" to 16, "bytes" to 0L, "total" to 0L))
                            }
                        }
                    }
                    "installApk" -> {
                        // 拉起安装器（第二轮反馈 C）：下载完成后自动调用。
                        // DownloadManager 的完成下载对当前 app（作为下载发起方）
                        // 可直接读，不需要 FileProvider / REQUEST_INSTALL_PACKAGES
                        // 声明——「安装未知应用」授权由系统安装器向用户索取。
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? Number)?.toLong()
                        val dm = getSystemService(DOWNLOAD_SERVICE) as DownloadManager
                        if (id == null || id < 0) {
                            result.success(false)
                        } else {
                            try {
                                val uri = dm.getUriForDownloadedFile(id)
                                if (uri == null) {
                                    result.success(false)
                                } else {
                                    val intent = Intent(Intent.ACTION_VIEW)
                                        .setDataAndType(
                                            uri,
                                            "application/vnd.android.package-archive")
                                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or
                                            Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    startActivity(intent)
                                    result.success(true)
                                }
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "openFile" -> {
                        // 系统打开文件（文件卡：非 md 文件走系统「打开方式」）。
                        // 具体写缓存 + FileProvider 在 PlatformFile.kt。
                        val args = call.arguments as? Map<*, *>
                        val name = args?.get("name") as? String
                        val mime = args?.get("mime") as? String
                        val bytes = args?.get("bytes") as? ByteArray
                        if (name.isNullOrBlank() || bytes == null) {
                            result.success(false)
                        } else {
                            result.success(PlatformFile.open(this, name, mime, bytes))
                        }
                    }
                    "shareFile" -> {
                        // 分享文件本体（产物卡/交付卡）；接收方拿到文件，
                        // 不是路径文本。写缓存 + FileProvider 在 PlatformFile.kt。
                        val args = call.arguments as? Map<*, *>
                        val name = args?.get("name") as? String
                        val mime = args?.get("mime") as? String
                        val bytes = args?.get("bytes") as? ByteArray
                        if (name.isNullOrBlank() || bytes == null) {
                            result.success(false)
                        } else {
                            result.success(PlatformFile.share(this, name, mime, bytes))
                        }
                    }
                    "saveFile" -> {
                        // 文件页「保存」：字节写进系统下载目录（PlatformMedia.kt）。
                        val args = call.arguments as? Map<*, *>
                        val name = args?.get("name") as? String
                        val mime = args?.get("mime") as? String
                        val bytes = args?.get("bytes") as? ByteArray
                        if (name.isNullOrBlank() || bytes == null) {
                            result.success(false)
                        } else {
                            result.success(PlatformMedia.saveBytes(this, name, mime, bytes))
                        }
                    }
                    "saveUrl" -> {
                        // 文件页「保存」：远程 URL 交给系统下载管理器（大文件不读内存）。
                        val args = call.arguments as? Map<*, *>
                        val name = args?.get("name") as? String
                        val mime = args?.get("mime") as? String
                        val url = args?.get("url") as? String
                        val headers = (args?.get("headers") as? Map<*, *>)
                            ?.entries
                            ?.associate { (k, v) -> k.toString() to v.toString() }
                        if (name.isNullOrBlank() || url.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            PlatformMedia.saveUrl(
                                this, name, mime, url, headers,
                            ) { ok -> result.success(ok) }
                        }
                    }
                    "shareUrl" -> {
                        // 文件页「分享」：原生流式下载到缓存后拉起系统分享。
                        val args = call.arguments as? Map<*, *>
                        val name = args?.get("name") as? String
                        val mime = args?.get("mime") as? String
                        val url = args?.get("url") as? String
                        val headers = (args?.get("headers") as? Map<*, *>)
                            ?.entries
                            ?.associate { (k, v) -> k.toString() to v.toString() }
                        if (name.isNullOrBlank() || url.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            PlatformMedia.shareUrl(
                                this, name, mime, url, headers,
                            ) { ok -> result.success(ok) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        speechChannel = SpeechChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        deviceToolsChannel = DeviceToolsChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    private val notifyPermissionRequest = 4301

    /** 从通知点进来：单例 Activity 不复用启动参数，靠 onNewIntent 补齐。 */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleNotifyIntent(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (deviceToolsChannel?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) return
        if (speechChannel?.onRequestPermissionsResult(requestCode, grantResults) == true) return
        if (requestCode != notifyPermissionRequest) return
        val result = notifyPermissionResult
        notifyPermissionResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        // 已授权但系统总开关关着也算发不出去，统一回 canPost。
        result?.success(granted && NotificationHelper.canPost(this))
    }

    /**
     * 把通知点击的 sessionId 转成 Flutter 事件：Flutter 侧已在监听就直接推，
     * 引擎还没起来（冷启动）就先存着等 takeLaunchTap 来取。
     */
    private fun handleNotifyIntent(intent: Intent?) {
        if (intent == null) return
        val sessionId = intent.getStringExtra(NotificationHelper.EXTRA_SESSION_ID)
        val key = intent.getStringExtra(NotificationHelper.EXTRA_KEY)
        if (sessionId.isNullOrBlank() && key.isNullOrBlank()) return
        val payload = HashMap<String, String>()
        if (!sessionId.isNullOrBlank()) payload["sessionId"] = sessionId
        if (!key.isNullOrBlank()) payload["key"] = key
        intent.removeExtra(NotificationHelper.EXTRA_SESSION_ID)
        intent.removeExtra(NotificationHelper.EXTRA_KEY)
        val channel = notifyChannel
        if (channel == null) {
            pendingTap = payload
        } else {
            channel.invokeMethod("tap", payload)
        }
    }

    // 选图请求码（pickImage：ACTION_GET_CONTENT 系统选择器，零权限零依赖）。
    private val pickImageRequest = 4201

    // 多选选图（pickImages）：同一个 pickImageResult 收口，靠请求码分辨，
    // 一次只允许一个在途请求；pickImagesLimit 是该次的张数上限（0 = 不限）。
    private val pickImagesRequest = 4202
    private var pickImagesLimit = 0
    private var pickImageResult: MethodChannel.Result? = null

    // 选本地文件（契约 A）：SAF ACTION_OPEN_DOCUMENT 请求码 + 独立结果槽。
    private val pickFileRequest = 4203
    private var pickFileResult: MethodChannel.Result? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (deviceToolsChannel?.onActivityResult(requestCode, resultCode, data) == true) return
        if (BeyondVpnChannel.onActivityResult(requestCode, resultCode, data)) return
        if (requestCode == pickFileRequest) {
            val result = pickFileResult
            pickFileResult = null
            if (result == null) return
            if (resultCode != RESULT_OK) {
                result.success(null)
                return
            }
            val uri: Uri? = data?.data
            if (uri == null) {
                result.success(null)
                return
            }
            result.success(cachePickedFile(uri))
            return
        }
        if (requestCode != pickImageRequest && requestCode != pickImagesRequest) return
        val multi = requestCode == pickImagesRequest
        val limit = pickImagesLimit
        val result = pickImageResult
        pickImageResult = null
        pickImagesLimit = 0
        if (result == null) return
        if (resultCode != RESULT_OK) {
            result.success(null)
            return
        }
        if (!multi) {
            val uri: Uri? = data?.data
            if (uri == null) {
                result.success(null)
                return
            }
            // 单选的返回形状保持不变（Map），老调用方不用动。
            result.success(cachePickedUri(uri))
            return
        }
        try {
            // 多选结果在 clipData 里（data.data 只是其中一张，甚至为空）。
            val uris = ArrayList<Uri>()
            val clip = data?.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i)?.uri?.let { uris.add(it) }
                }
            }
            if (uris.isEmpty()) data?.data?.let { uris.add(it) }
            if (uris.isEmpty()) {
                result.success(null)
                return
            }
            // 上限只截断、不报错：多勾的那几张本来就没有位置放，Dart 侧也按
            // remaining 传了 limit。
            val picked = ArrayList<Map<String, String>>()
            for (uri in uris.take(if (limit > 0) limit else uris.size)) {
                picked.add(cachePickedUri(uri))
            }
            result.success(picked)
        } catch (e: Exception) {
            result.success(listOf(mapOf("error" to "读取图片失败：${e.message ?: "未知错误"}")))
        }
    }

    /**
     * 把选择器给的一张图落进应用缓存目录（content:// URI 跨进程读取不稳定）。
     *
     * 单张失败只回 `{error}`，不影响同批其它张：按字节魔数定真实类型（不信
     * DISPLAY_NAME——华为常无扩展名/纯数字），内核不收的格式（HEIC/HEIF/BMP/
     * AVIF）在客户端转码成 JPEG/PNG 后再发。
     */
    private fun cachePickedUri(uri: Uri): Map<String, String> {
        return try {
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            if (bytes == null) {
                mapOf("error" to "读取图片失败，请重新选择")
            } else {
                when (val prepared = ImagePickHelper.prepare(bytes)) {
                    is ImagePickHelper.Prepared.Failure ->
                        mapOf("error" to prepared.message)
                    is ImagePickHelper.Prepared.Success -> {
                        val cacheFile =
                            File(cacheDir, ImagePickHelper.cacheFileName(prepared.extension))
                        cacheDir.mkdirs()
                        cacheFile.writeBytes(prepared.bytes)
                        mapOf(
                            "path" to cacheFile.absolutePath,
                            "name" to ImagePickHelper.displayName(
                                queryDisplayName(uri),
                                prepared.mediaType,
                            ),
                            "mediaType" to prepared.mediaType,
                        )
                    }
                }
            }
        } catch (e: Exception) {
            // 不再静默吞掉：把可读原因回传，由 Dart 侧弹 SnackBar。
            mapOf("error" to "读取图片失败：${e.message ?: "未知错误"}")
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, null, null, null, null)?.use { c ->
            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && c.moveToFirst()) return c.getString(idx)
        }
        return null
    }

    /**
     * 把 SAF 选中的文件字节复制进应用 cacheDir（content:// URI 跨进程读不稳定），
     * 返回 {path,name,size}；size 为十进制字节字符串。失败只回 {error}，
     * 由 Dart 侧按 pickImage 同风格透出给 UI。
     */
    private fun cachePickedFile(uri: Uri): Map<String, String> {
        return try {
            // 持久读授权（部分 DocumentsProvider 不支持，忽略即可）。
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            } catch (_: Exception) {
                // 不支持持久授权时，本次 startActivityForResult 的临时授权已够读。
            }
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            if (bytes == null) {
                mapOf("error" to "读取文件失败，请重新选择")
            } else {
                val name = queryDisplayName(uri)?.takeIf { it.isNotBlank() } ?: "file"
                val safeName = name.replace('/', '_').replace('\\', '_')
                val cacheFile = File(cacheDir, "pick-${System.currentTimeMillis()}-$safeName")
                cacheDir.mkdirs()
                cacheFile.writeBytes(bytes)
                mapOf(
                    "path" to cacheFile.absolutePath,
                    "name" to name,
                    "size" to bytes.size.toString(),
                )
            }
        } catch (e: Exception) {
            mapOf("error" to "读取文件失败：${e.message ?: "未知错误"}")
        }
    }

    private fun ensureTts() {
        if (tts != null) return
        tts = TextToSpeech(this) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            if (ttsReady) {
                tts?.language = Locale.getDefault()
                val queued = pendingSpeak
                pendingSpeak = null
                if (queued != null) speakNow(queued)
            }
        }
    }

    private fun speakNow(text: String): Boolean {
        val engine = tts ?: return false
        // 四参重载（三参已废弃）；QUEUE_FLUSH 打断上一次朗读。
        val r = engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "dsh-chat-$text.hashCode()")
        return r == TextToSpeech.SUCCESS
    }

    override fun onDestroy() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ttsReady = false
        pendingSpeak = null
        speechChannel?.dispose()
        speechChannel = null
        deviceToolsChannel?.dispose()
        deviceToolsChannel = null
        super.onDestroy()
    }
    /**
     * 当前设备展示名：优先系统设置里的设备名（Android 7.1+），
     * 回退「厂商 + 型号」，再回退 Android。
     */
    private fun deviceDisplayName(): String {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                val configured = Settings.Global.getString(
                    contentResolver,
                    Settings.Global.DEVICE_NAME,
                )
                if (!configured.isNullOrBlank()) return configured.trim()
            }
        } catch (_: Exception) {
            // 某些 ROM 不允许读该设置，继续走型号回退。
        }
        val manufacturer = Build.MANUFACTURER?.trim().orEmpty()
        val model = Build.MODEL?.trim().orEmpty()
        return when {
            model.isBlank() -> manufacturer.ifBlank { "Android" }
            manufacturer.isBlank() || model.startsWith(manufacturer, ignoreCase = true) -> model
            else -> "$manufacturer $model"
        }
    }

}
