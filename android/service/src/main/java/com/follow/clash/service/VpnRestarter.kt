package com.follow.clash.service

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder
import android.provider.Settings
import androidx.core.content.edit
import com.follow.clash.common.GlobalState

/**
 * Runs beside the VPN for the system to start it again after killing the process. It may forget the
 * VPN service itself when the TUN goes. After an update it starts no service again, so the run is
 * also written down, for this boot.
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
        private const val BOOT = "boot"

        private val Context.restarter get() = Intent(this, VpnRestarter::class.java)

        private val Context.runs get() = getSharedPreferences("vpn_runs", MODE_PRIVATE)

        private val Context.boot
            get() = Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, 0)

        fun wasRunning(context: Context): Boolean =
            context.runs.getInt(BOOT, -1) == context.boot

        fun start(context: Context) {
            context.runs.edit { putInt(BOOT, context.boot) }
            runCatching { context.startService(context.restarter) }
                .onFailure { error -> GlobalState.log("Unable to start the VPN restarter: $error") }
        }

        fun stop(context: Context) {
            context.runs.edit { remove(BOOT) }
            context.stopService(context.restarter)
        }
    }
}
