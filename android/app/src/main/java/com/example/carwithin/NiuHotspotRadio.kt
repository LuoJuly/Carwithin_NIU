package com.example.carwithin

import android.net.wifi.SoftApConfiguration

/** Only configuration returned by the hotspot reservation. No credentials or client Wi-Fi data. */
internal data class NiuHotspotRadio(
    val channels: List<Pair<Int, Int>> = emptyList(),
    val securityType: Int? = null,
) {
    fun diagnostic(): String {
        val unknown = NiuLoc.tr("未知")
        val security = when (securityType) {
            SoftApConfiguration.SECURITY_TYPE_OPEN -> NiuLoc.tr("开放网络")
            SoftApConfiguration.SECURITY_TYPE_WPA2_PSK -> "WPA2-PSK"
            SoftApConfiguration.SECURITY_TYPE_WPA3_SAE_TRANSITION -> "WPA2-PSK/WPA3-SAE"
            SoftApConfiguration.SECURITY_TYPE_WPA3_SAE -> "WPA3-SAE"
            SoftApConfiguration.SECURITY_TYPE_WPA3_OWE_TRANSITION -> "Open/OWE"
            SoftApConfiguration.SECURITY_TYPE_WPA3_OWE -> "OWE"
            else -> unknown
        }
        val radios = channels.ifEmpty { listOf(0 to -1) }.joinToString(" / ") { (mask, number) ->
            val bands = buildList {
                if (mask and SoftApConfiguration.BAND_2GHZ != 0) add("2.4")
                if (mask and SoftApConfiguration.BAND_5GHZ != 0) add("5")
                if (mask and SoftApConfiguration.BAND_6GHZ != 0) add("6")
                if (mask and SoftApConfiguration.BAND_60GHZ != 0) add("60")
            }
            val band = if (bands.isEmpty()) unknown else bands.joinToString("/") + " GHz"
            val channel = when {
                number == 0 -> NiuLoc.tr("自动")
                number > 0 -> number.toString()
                else -> unknown
            }
            NiuLoc.template("频段 {1} · 信道 {2}", band, channel)
        }
        return NiuLoc.template("临时热点系统返回配置 · {1} · 加密方式 {2}", radios, security)
    }
}
