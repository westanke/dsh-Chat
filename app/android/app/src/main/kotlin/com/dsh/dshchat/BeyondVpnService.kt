package com.dsh.dshchat

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/**
 * 比扬云连接的 TUN 数据面（Android VpnService）。
 *
 * 职责边界：只负责把系统 TUN fd 的 IP 包读出来推给 EventChannel、把 Dart 写下来的包
 * 灌回 TUN fd。加密 / SMux / 握手全部在 Dart 侧（dsh/beyondvpn 上层），这里不做任何加密。
 *
 * 生命周期：startForegroundService → onStartCommand(ACTION_START) → Builder.establish()
 * → 读线程循环 read(65536) → sink.success(Uint8List)；stop() → stopService → onDestroy
 * 关 fd / 停线程 / 清 sink。读异常会 sink.error 并清 running，Dart 据此决定重连。
 */
class BeyondVpnService : VpnService() {
    companion object {
        const val ACTION_START = "com.dsh.dshchat.beyondvpn.START"
        const val ACTION_STOP = "com.dsh.dshchat.beyondvpn.STOP"
        const val EXTRA_CONFIG = "config"

        private const val TAG = "BeyondVpnService"
        private const val NOTIFICATION_ID = 8101
        private const val CHANNEL_ID = "beyond_vpn"
        private const val READ_BUFFER_SIZE = 65536
        private const val START_TIMEOUT_MS = 10_000L

        // 供 MethodChannel 读状态 / 推包；跨线程写用 @Volatile，EventSink 的回调一律 post 到主线程。
        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var tunnelIp: String = ""
            private set

        @Volatile
        var dnsServers: List<String> = emptyList()
            private set

        @Volatile
        var routeCount: Int = 0
            private set

        @Volatile
        var mtu: Int = 0
            private set

        @Volatile
        var lastError: String = ""
            private set

        @Volatile
        var eventSink: EventChannel.EventSink? = null

        @Volatile
        private var outputStream: OutputStream? = null

        @Volatile
        private var inputStream: InputStream? = null

        @Volatile
        private var parcelFd: ParcelFileDescriptor? = null

        @Volatile
        private var readThread: Thread? = null

        @Volatile
        private var stopRequested: Boolean = false

        // start() 是异步的：服务起来后才能真正 establish()。用序号防止超时回调误伤下一次 start。
        @Volatile
        private var startSeq: Int = 0

        @Volatile
        private var pendingStart: MethodChannel.Result? = null

        private val mainHandler = Handler(Looper.getMainLooper())

        /** 登记 start() 的 result；返回序号供超时/失败时精确结算。每条分支恰好回一次 result。 */
        fun beginStart(result: MethodChannel.Result): Int {
            val seq = ++startSeq
            pendingStart = result
            mainHandler.postDelayed({ finishStart(false, seq) }, START_TIMEOUT_MS)
            return seq
        }

        /** seq 不匹配说明是上一次 start 的迟到回调，直接丢弃。 */
        fun finishStart(ok: Boolean, seq: Int = startSeq) {
            if (seq != startSeq) return
            val r = pendingStart ?: return
            pendingStart = null
            r.success(ok)
        }

        /** stop() 同步清静态状态，让紧随其后的 status() 立刻拿到 running=false。 */
        fun markStopped() {
            stopRequested = true
            isRunning = false
            tunnelIp = ""
            outputStream = null
        }

        /** Dart 侧 write(Uint8List) 的落点：把一个完整 IP 包写进 TUN。 */
        fun writePacket(bytes: ByteArray): Boolean {
            val out = outputStream ?: return false
            return try {
                out.write(bytes)
                true
            } catch (e: IOException) {
                lastError = "写 TUN 失败: ${e.message ?: e.javaClass.simpleName}"
                Log.w(TAG, lastError)
                false
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val cfg = intent.getBundleExtra(EXTRA_CONFIG)
                if (cfg == null) {
                    failStart("配置缺失")
                    stopSelf()
                } else {
                    startTunnel(cfg)
                }
            }
            ACTION_STOP -> {
                stopTunnel()
                stopSelf()
            }
            else -> {
                // 系统重建（无 Intent）时不猜配置：Dart 侧会重新调 start() 建隧道。
                stopSelf()
            }
        }
        // 隧道生死由 Dart 显式 stop() 控制，不希望系统在异常后被拉起时留下幽灵状态。
        return START_NOT_STICKY
    }

    private fun startTunnel(cfg: Bundle) {
        if (isRunning) {
            finishStart(true)
            return
        }
        stopRequested = false
        lastError = ""
        try {
            showForegroundNotification()
            val ip = cfg.getString("networkIp").orEmpty()
            if (ip.isBlank()) throw IllegalArgumentException("networkIp 为空")

            // Kotlin 把 Builder 映射为需外部实例的 inner class：在 VpnService 内直接 Builder() 即可。
            val builder = Builder().setSession("比扬云连接")
            val maskPrefix = cfg.getInt("maskPrefix", 0)
            val maskText = cfg.getString("maskText").orEmpty()
            // 该 SDK 的 Builder 只暴露 addAddress(String, Int)：点分掩码统一折算成前缀长度。
            val prefix = when {
                maskPrefix in 1..128 -> maskPrefix
                maskText.isNotBlank() -> maskToPrefix(maskText, ip)
                else -> if (ip.contains(":")) 64 else 24
            }
            builder.addAddress(ip, prefix)

            // 对齐官方：额外挂一条 IPv6 ULA 地址与路由（仅本地地址空间，不冒品牌）。
            builder.addAddress("2001:db8::1", 64)
            builder.addRoute("2001:db8::", 64)

            // 对齐官方 TunnelVpnService.prepareRoutes：网关前三段 + .0/mask
            // 必须显式加路由。只靠 server 下发的 routes 时，桥的 100.64.x.x
            // 可能不在路由表里，流量从物理网卡出去 → 虚拟网端点探活超时。
            val gateway = cfg.getString("gateway").orEmpty()
            val routeAddresses = LinkedHashSet<String>()
            val routeSpecs = cfg.getStringArray("routes")?.toList().orEmpty()
            for (route in routeSpecs) {
                val address = route.trim().split("/", limit = 2).first()
                if (address.isEmpty() || !routeAddresses.add(address)) continue
                addRouteSpec(builder, route)
            }
            val gwParts = gateway.split(".")
            if (gwParts.size == 4) {
                val subnet = "${gwParts[0]}.${gwParts[1]}.${gwParts[2]}.0"
                if (routeAddresses.add(subnet)) builder.addRoute(subnet, prefix)
            }
            val servers = cfg.getStringArray("dns")?.toList().orEmpty()
            for (dns in servers) builder.addDnsServer(dns)

            val mtuValue = cfg.getInt("mtu", 1500)
            builder.setMtu(mtuValue)

            val fd = builder.establish()
                ?: throw IOException("establish() 返回 null（可能被其它 VPN 占用或用户拒绝）")

            parcelFd = fd
            inputStream = FileInputStream(fd.fileDescriptor)
            outputStream = FileOutputStream(fd.fileDescriptor)

            tunnelIp = ip
            dnsServers = servers
            routeCount = routeAddresses.size + 1
            mtu = mtuValue
            isRunning = true
            startReadLoop()
            finishStart(true)
            Log.i(TAG, "TUN 已建立 ip=$ip mtu=$mtuValue routes=${routeAddresses.size} dns=${servers.size}")
        } catch (e: Exception) {
            failStart(e.message ?: e.javaClass.simpleName)
            stopForegroundCompat()
            stopSelf()
        }
    }

    /** routes 元素形如 "0.0.0.0/0"、"2001:db8::/64"；无斜杠时按地址族补默认前缀。 */
    private fun addRouteSpec(builder: Builder, spec: String) {
        val text = spec.trim()
        if (text.isEmpty()) return
        val parts = text.split("/", limit = 2)
        val addr = parts[0]
        val prefix = parts.getOrNull(1)?.toIntOrNull() ?: if (addr.contains(":")) 128 else 32
        builder.addRoute(addr, prefix)
    }

    /** "255.255.255.0" → 24；"24" → 24；非法值回落到地址族默认前缀。 */
    private fun maskToPrefix(mask: String, ip: String): Int {
        val text = mask.trim()
        text.toIntOrNull()?.let { return it }
        if (text.contains(".")) {
            val parts = text.split(".")
            if (parts.size == 4) {
                var bits = 0
                for (part in parts) {
                    val octet = part.toIntOrNull() ?: return if (ip.contains(":")) 64 else 24
                    bits += Integer.bitCount(octet and 0xFF)
                }
                return bits
            }
        }
        return if (ip.contains(":")) 64 else 24
    }

    private fun startReadLoop() {
        val input = inputStream ?: return
        readThread = Thread({
            val buf = ByteArray(READ_BUFFER_SIZE)
            while (!stopRequested) {
                try {
                    val n = input.read(buf)
                    if (n < 0) {
                        if (!stopRequested) emitError("TUN_EOF", "TUN 读到文件结尾")
                        break
                    }
                    if (n == 0) continue
                    val packet = buf.copyOf(n)
                    mainHandler.post {
                        if (!stopRequested) eventSink?.success(packet)
                    }
                } catch (e: IOException) {
                    if (!stopRequested) emitError("TUN_READ_FAILED", e.message ?: "读取 TUN 失败")
                    break
                } catch (e: Exception) {
                    if (!stopRequested) emitError("TUN_READ_FAILED", e.message ?: "读取 TUN 异常")
                    break
                }
            }
            if (!stopRequested) {
                // 非用户主动停止的退出：把运行态摘掉并停服务，Dart 收到 error 后决定重连。
                Log.w(TAG, "读线程意外退出，停止隧道")
                stopTunnel()
                stopSelf()
            }
        }, "beyondvpn-read").apply {
            isDaemon = true
            start()
        }
    }

    private fun emitError(code: String, message: String) {
        lastError = message
        mainHandler.post { eventSink?.error(code, message, null) }
    }

    private fun failStart(message: String) {
        Log.e(TAG, "启动失败: $message")
        lastError = message
        emitError("TUN_START_FAILED", message)
        finishStart(false)
    }

    private fun stopTunnel() {
        stopRequested = true
        isRunning = false
        tunnelIp = ""
        routeCount = 0
        mtu = 0
        outputStream = null
        inputStream = null
        stopForegroundCompat()
        cleanupFd()
    }

    private fun cleanupFd() {
        try {
            readThread?.interrupt()
        } catch (_: Exception) {
            // 忽略。
        }
        readThread = null
        try {
            inputStream?.close()
        } catch (_: IOException) {
            // 忽略。
        }
        try {
            outputStream?.close()
        } catch (_: IOException) {
            // 忽略。
        }
        try {
            parcelFd?.close()
        } catch (_: IOException) {
            // 忽略。
        }
        inputStream = null
        outputStream = null
        parcelFd = null
        eventSink = null
    }

    override fun onDestroy() {
        stopTunnel()
        super.onDestroy()
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    /** 前台通知：Android 8+ 必须有 channel，14+ 必须带 specialUse 类型，否则 startForeground 崩。 */
    private fun showForegroundNotification() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            nm.getNotificationChannel(CHANNEL_ID) == null
        ) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "比扬云连接", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "VPN 隧道运行中的常驻通知"
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                },
            )
        }
        val tap = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            tap,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("比扬云连接")
            .setContentText("隧道运行中，点击返回应用")
            .setContentIntent(pi)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            @Suppress("DEPRECATION")
            startForeground(NOTIFICATION_ID, notification)
        }
    }
}
