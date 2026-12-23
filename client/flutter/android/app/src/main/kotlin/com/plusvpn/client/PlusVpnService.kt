package com.plusvpn.client

import android.net.VpnService
import android.content.Intent
import android.os.IBinder

/**
 * Android VPN service entry point.
 *
 * The WireGuard backend must be attached before this service establishes a
 * tunnel. This scaffold deliberately does not call Builder.establish() or
 * report a connected state, so the app cannot display a false connection.
 */
class PlusVpnService : VpnService() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Tunnel creation is intentionally deferred until WireGuard integration.
        stopSelf(startId)
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = super.onBind(intent)
}
