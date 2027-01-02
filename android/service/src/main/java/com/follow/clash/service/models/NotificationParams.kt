package com.follow.clash.service.models

data class NotificationParams(
    val title: String = "Myntra",
    val stopText: String = "STOP",
    val onlyStatisticsProxy: Boolean = false,
    val showStopAction: Boolean = true,
    /** Set while the TUN holds traffic back, in place of the speed. */
    val heldText: String? = null,
    val reconnectText: String = "Reconnect",
)
