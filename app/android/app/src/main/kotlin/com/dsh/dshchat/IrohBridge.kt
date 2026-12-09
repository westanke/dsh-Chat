package com.dsh.dshchat

import android.content.Context
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * iroh 隧道（实验性）：**在 App 进程内**跑，不是拉子进程。
 *
 * 为什么不 `Process.start` 一个可执行文件：iroh 依赖 netdev / n0-dns-resolver，
 * 这两者在 Android 上必须通过 JNI 取 Application context；纯可执行文件没有 JVM，
 * 枚举网卡时必然 panic（`android context was not initialized`），现象是
 * 「进程在跑、本地端口在听，但连接永远建不起来」。所以走 `System.loadLibrary` +
 * JNI（Rust 侧 `sidecar/src/jni_bridge.rs` 负责注入 ndk-context 后起隧道）。
 */
object IrohBridge {
    private const val TAG = "IrohBridge"

    /** 只在第一次用到时加载；包没带 .so 时降级为「启动失败」，不炸整个 App。 */
    private val loaded: Boolean by lazy {
        try {
            System.loadLibrary("iroh_bridge")
            true
        } catch (e: Throwable) {
            Log.w(TAG, "loadLibrary(iroh_bridge) 失败: ${e.message}")
            false
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result, appContext: Context) {
        when (call.method) {
            "start" -> {
                val ticket = call.argument<String>("ticket").orEmpty()
                val relayMode = call.argument<String>("relayMode") ?: "ap"
                val relayUrl = call.argument<String>("relayUrl").orEmpty()
                val port = call.argument<Int>("port") ?: 0
                if (ticket.isBlank() || port <= 0) {
                    result.error("bad_args", "ticket 或 port 缺失", null)
                    return
                }
                if (!loaded) {
                    result.error("no_lib", "libiroh_bridge.so 没打进包里", null)
                    return
                }
                result.success(startNative(appContext, ticket, relayMode, relayUrl, port))
            }
            else -> result.notImplemented()
        }
    }

    /** 0 = 已开始建连；负数 = 失败（Rust 侧日志走 logcat 的 `sidecar` tag）。 */
    @JvmStatic
    external fun startNative(
        ctx: Context,
        ticket: String,
        relayMode: String,
        relayUrl: String,
        port: Int,
    ): Int
}
