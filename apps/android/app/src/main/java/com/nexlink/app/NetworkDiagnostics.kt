package com.nexlink.app

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import java.net.Inet4Address

data class LocalNetworkSnapshot(
    val isConnected: Boolean,
    val isLocalTransport: Boolean,
    val transportLabel: String,
    val localIPv4: String?
)

object NetworkDiagnostics {
    fun inspect(context: Context): LocalNetworkSnapshot {
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return LocalNetworkSnapshot(false, false, "Unavailable", null)

        val network = manager.activeNetwork
            ?: return LocalNetworkSnapshot(false, false, "Disconnected", null)

        val capabilities = manager.getNetworkCapabilities(network)
            ?: return LocalNetworkSnapshot(false, false, "Unknown", null)

        val isWifi = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        val isEthernet = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        val transportLabel = when {
            isWifi -> "Wi-Fi"
            isEthernet -> "Ethernet"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "Cellular (no mDNS)"
            else -> "Other"
        }

        val linkProperties = manager.getLinkProperties(network)
        val ipv4 = linkProperties?.linkAddresses
            ?.mapNotNull { it.address as? Inet4Address }
            ?.firstOrNull { !it.isLoopbackAddress }
            ?.hostAddress

        return LocalNetworkSnapshot(
            isConnected = true,
            isLocalTransport = isWifi || isEthernet,
            transportLabel = transportLabel,
            localIPv4 = ipv4
        )
    }
}
