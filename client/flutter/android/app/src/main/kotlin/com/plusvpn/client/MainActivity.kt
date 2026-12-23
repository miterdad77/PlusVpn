package com.plusvpn.client

import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val tunnelChannel = "plusvpn/tunnel"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, tunnelChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val permissionIntent = VpnService.prepare(this)
                        if (permissionIntent != null) {
                            startActivityForResult(permissionIntent, VPN_PERMISSION_REQUEST)
                            result.error(
                                "VPN_PERMISSION_REQUIRED",
                                "Android VPN permission must be granted before starting a tunnel.",
                                null
                            )
                        } else {
                            result.error(
                                "WIREGUARD_ENGINE_NOT_READY",
                                "VPN permission is granted, but the WireGuard tunnel engine has not been integrated yet.",
                                null
                            )
                        }
                    }
                    "disconnect" -> {
                        stopService(Intent(this, PlusVpnService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    companion object {
        private const val VPN_PERMISSION_REQUEST = 7401
    }
}
