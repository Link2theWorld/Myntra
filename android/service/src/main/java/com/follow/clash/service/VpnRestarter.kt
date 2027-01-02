package com.follow.clash.service

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import com.follow.clash.common.GlobalState

/**
 * Runs beside the VPN for the system to start it again after killing the process. The system does
 * not do that for the VPN service, which it forgets as soon as the TUN is gone.
 */
class VpnRestarter : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            notifyVpnStartRequested()
        }
        return START_STICKY
    }

    companion object {
        private val Context.restarter get() = Intent(this, VpnRestarter::class.java)

        fun start(context: Context) {
            runCatching { context.startService(context.restarter) }
                .onFailure { error -> GlobalState.log("Unable to start the VPN restarter: $error") }
        }

        fun stop(context: Context) {
            context.stopService(context.restarter)
        }
    }
}
