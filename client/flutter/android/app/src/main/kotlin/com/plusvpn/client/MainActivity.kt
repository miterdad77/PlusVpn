package com.plusvpn.client

import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import java.io.ByteArrayInputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val tunnelChannel = "plusvpn/tunnel"
    private val eventChannel = "plusvpn/tunnel_events"
    private lateinit var backend: GoBackend
    private val tunnelExecutor = Executors.newSingleThreadExecutor()
    private var eventSink: EventChannel.EventSink? = null
    private var pendingConfig: Config? = null
    private var pendingResult: MethodChannel.Result? = null

    private val tunnel = object : Tunnel {
        override fun getName(): String = "PlusVPN"
        override fun onStateChange(newState: Tunnel.State) {
            runOnUiThread {
                eventSink?.success(mapOf("connected" to (newState == Tunnel.State.UP), "state" to newState.toString()))
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        backend = GoBackend(applicationContext)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                    events?.success(mapOf("connected" to (backend.getState(tunnel) == Tunnel.State.UP)))
                }
                override fun onCancel(arguments: Any?) { eventSink = null }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, tunnelChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val profile = call.argument<String>("profileContent")
                        if (profile.isNullOrBlank()) {
                            result.error("PROFILE_CONTENT_MISSING", "Import a WireGuard .conf profile first.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            pendingConfig = Config.parse(ByteArrayInputStream(profile.toByteArray(Charsets.UTF_8)))
                            pendingResult = result
                            val permissionIntent = VpnService.prepare(this)
                            if (permissionIntent != null) {
                                startActivityForResult(permissionIntent, VPN_PERMISSION_REQUEST)
                            } else {
                                startPendingTunnel()
                            }
                        } catch (e: Exception) {
                            pendingConfig = null
                            pendingResult = null
                            result.error("INVALID_WIREGUARD_CONFIG", e.message ?: "Invalid WireGuard configuration.", null)
                        }
                    }
                    "disconnect" -> {
                        tunnelExecutor.execute {
                            try {
                                backend.setState(tunnel, Tunnel.State.DOWN, null)
                                runOnUiThread {
                                    eventSink?.success(mapOf("connected" to false, "state" to "DOWN"))
                                    result.success(null)
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("WIREGUARD_DISCONNECT_FAILED", e.message, null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startPendingTunnel() {
        val config = pendingConfig
        val result = pendingResult
        pendingConfig = null
        pendingResult = null
        if (config == null || result == null) return
        tunnelExecutor.execute {
            try {
                val state = backend.setState(tunnel, Tunnel.State.UP, config)
                runOnUiThread {
                    eventSink?.success(mapOf("connected" to (state == Tunnel.State.UP), "state" to state.toString()))
                    result.success(null)
                }
            } catch (e: Exception) {
                runOnUiThread {
                    eventSink?.success(mapOf("connected" to false, "state" to "DOWN"))
                    result.error("WIREGUARD_CONNECT_FAILED", e.message ?: "Could not start WireGuard tunnel.", null)
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_PERMISSION_REQUEST) {
            if (resultCode == RESULT_OK) startPendingTunnel()
            else {
                pendingConfig = null
                pendingResult?.error("VPN_PERMISSION_DENIED", "Android VPN permission was denied.", null)
                pendingResult = null
            }
        }
    }

    companion object {
        private const val VPN_PERMISSION_REQUEST = 7401
    }
}
