package com.loxcloud.clash.service.models

data class NotificationParams(
    val title: String = "LoxCloud",
    val stopText: String = "STOP",
    val onlyStatisticsProxy: Boolean = false,
    val showStopAction: Boolean = true,
)
