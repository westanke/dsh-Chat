package com.dsh.dshchat

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import android.util.Log
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 比扬云连接的 Flutter 桥（MethodChannel `dsh/beyondvpn` + EventChannel `dsh/beyondvpn/packets`）。
 *
 * 与 Dart 侧契约：
 * - prepare() → bool：已授权回 true；需授权时挂起 result 起系统面板，由 MainActivity.onActivityResult 回传。
 * - start(config) → bool：起前台服务建 TUN，establish() 成功/失败/10s 超时结算这一次 result。
 * - stop() → bool：停服务、关 fd。
 * - status() → Map：running / tunnelIp / dns / routes / mtu / lastError。
 * - write(Uint8List) → bool：把 IP 包写进 TUN fd。
 * - packets 流：TUN 读到的每个完整 IP 包以 Uint8List 推给 Dart，异常走 sink.error。
 *
 * 加密 / SMux / 握手不在这里——全部由 Dart 上层做。
 */
object BeyondVpnChannel {
    private const val TAG = "BeyondVpnChannel"
    const val VPN_PREPARE_REQUEST = 0x5B07

    // 同时只允许一个在途 prepare（每个分支恰好回一次 result）。
    private var pendingPrepare: MethodChannel.Result? = null

    /** MainActivity.configureFlutterEngine 里唯一一行接线。 */
    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, "dsh/beyondvpn").setMethodCallHandler { call, result ->
            handle(call, result, activity)
        }
        EventChannel(messenger, "dsh/beyondvpn/packets").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                // 读线程在后台，写 EventSink 统一 post 主线程（见 BeyondVpnService）。
                BeyondVpnService.eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                BeyondVpnService.eventSink = null
            }
        })
    }

    /** MainActivity.onActivityResult 里一行转发；返回 true 表示这条结果已被消费。 */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != VPN_PREPARE_REQUEST) return false
        val r = pendingPrepare
        pendingPrepare = null
        r?.success(resultCode == Activity.RESULT_OK)
        return true
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result, activity: Activity) {
        when (call.method) {
            "prepare" -> doPrepare(activity, result)
            "start" -> doStart(call, activity, result)
            "stop" -> doStop(activity, result)
            "status" -> doStatus(result)
            "write" -> doWrite(call, result)
            else -> result.notImplemented()
        }
    }

    private fun doPrepare(activity: Activity, result: MethodChannel.Result) {
        val intent = try {
            VpnService.prepare(activity)
        } catch (e: Exception) {
            result.error("PREPARE_FAILED", e.message, null)
            return
        }
        if (intent == null) {
            result.success(true)
            return
        }
        if (pendingPrepare != null) {
            result.success(false)
            return
        }
        pendingPrepare = result
        activity.startActivityForResult(intent, VPN_PREPARE_REQUEST)
    }

    private fun doStart(call: MethodCall, activity: Activity, result: MethodChannel.Result) {
        // 双保险：用户没授权就直接失败，不进前台服务。
        if (VpnService.prepare(activity) != null) {
            result.success(false)
            return
        }
        val args = call.arguments as? Map<*, *>
        if (args == null) {
            result.error("bad_args", "参数不是 Map", null)
            return
        }
        // Dart 的 BeyondNetwork.toJson() 发的是 ip；鸿蒙端两键都认。
        // 这里同样兼容，避免旧包只读 networkIp 导致 bad_args → TUN 起不来。
        val ip = (args["networkIp"] as? String)
            ?.takeIf { it.isNotBlank() }
            ?: (args["ip"] as? String)
        if (ip.isNullOrBlank()) {
            Log.e(TAG, "start 缺少 networkIp/ip，收到键: ${args.keys}")
            result.error("bad_args", "networkIp/ip 缺失", null)
            return
        }
        val cfg = Bundle().apply {
            putString("networkIp", ip)
            when (val mask = args.get("mask")) {
                is Number -> putInt("maskPrefix", mask.toInt())
                else -> putString("maskText", mask?.toString().orEmpty())
            }
            putStringArray("routes", stringList(args.get("routes")))
            putStringArray("dns", stringList(args.get("dns")))
            putString("gateway", args.get("gateway") as? String)
            putInt("mtu", (args.get("mtu") as? Number)?.toInt() ?: 1500)
        }
        val seq = BeyondVpnService.beginStart(result)
        val intent = Intent(activity, BeyondVpnService::class.java).apply {
            action = BeyondVpnService.ACTION_START
            putExtra(BeyondVpnService.EXTRA_CONFIG, cfg)
        }
        try {
            // API 26+ 必须用 startForegroundService，否则后台启动被系统拦。
            ContextCompat.startForegroundService(activity, intent)
        } catch (e: Exception) {
            Log.e(TAG, "启动前台服务失败: ${e.message}")
            BeyondVpnService.finishStart(false, seq)
        }
    }

    private fun stringList(value: Any?): Array<String> =
        (value as? List<*>)?.mapNotNull { it as? String }?.toTypedArray() ?: emptyArray()

    private fun doStop(activity: Activity, result: MethodChannel.Result) {
        activity.stopService(Intent(activity, BeyondVpnService::class.java))
        BeyondVpnService.markStopped()
        result.success(true)
    }

    private fun doStatus(result: MethodChannel.Result) {
        result.success(
            mapOf(
                "running" to BeyondVpnService.isRunning,
                "tunnelIp" to BeyondVpnService.tunnelIp,
                "dns" to BeyondVpnService.dnsServers,
                "routes" to BeyondVpnService.routeCount,
                "mtu" to BeyondVpnService.mtu,
                "lastError" to BeyondVpnService.lastError,
            ),
        )
    }

    private fun doWrite(call: MethodCall, result: MethodChannel.Result) {
        // Dart Uint8List 过 MethodChannel 是 ByteArray；同时兼容 List<number> 以防上层换成 JSON 数组。
        val bytes = when (val arg = call.arguments) {
            is ByteArray -> arg
            is List<*> -> ByteArray(arg.size) { i -> (arg[i] as? Number)?.toInt()?.toByte() ?: 0 }
            else -> {
                result.success(false)
                return
            }
        }
        result.success(BeyondVpnService.writePacket(bytes))
    }
}
