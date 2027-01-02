package com.follow.clash.models

import com.follow.clash.service.models.VpnOptions
import com.google.gson.JsonObject

data class SharedState(
    val startTip: String = "Starting VPN...",
    val stopTip: String = "Stopping VPN...",
    val localNetworkTip: String =
        "Local network permission denied: using the gvisor stack, LAN is unreachable.",
    val currentProfileName: String = "Myntra",
    val stopText: String = "Stop",
    val onlyStatisticsProxy: Boolean = false,
    val showStopAction: Boolean = true,
    val heldText: String = "Network blocked",
    val heldRetryingText: String = "Network blocked, reconnecting...",
    val reconnectText: String = "Reconnect",
    val mitm: Boolean = false,
    /** The user agreed to the gap in which the system changes the VPN's apps. */
    val movesApps: Boolean = false,
    val vpnOptions: VpnOptions? = null,
    // The Core's own setup params, handed on as Flutter wrote them.
    val setupParams: JsonObject? = null,
)
