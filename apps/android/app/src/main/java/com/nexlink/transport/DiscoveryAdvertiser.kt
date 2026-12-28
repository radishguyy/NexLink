package com.nexlink.transport

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import com.nexlink.app.DeviceIdentity
import java.net.ServerSocket

sealed interface DiscoveryState {
    data object Stopped : DiscoveryState
    data object Starting : DiscoveryState
    data class Advertising(val serviceName: String, val port: Int) : DiscoveryState
    data class Error(val message: String) : DiscoveryState

    val label: String
        get() = when (this) {
            Stopped -> "Stopped"
            Starting -> "Starting…"
            is Advertising -> "Advertising ($serviceName:$port)"
            is Error -> "Error: $message"
        }
}

/**
 * Advertises a lightweight Bonjour-compatible `_nexlink._tcp.` service using Android NsdManager.
 * Exposes only minimal discovery metadata and NEVER advertises ADB ports or pairing secrets.
 */
class DiscoveryAdvertiser(
    private val context: Context,
    private val onStateChanged: (DiscoveryState) -> Unit
) {
    private val nsdManager: NsdManager? =
        context.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val multicastLock: WifiManager.MulticastLock? =
        (context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager)
            ?.createMulticastLock("nexlink_mdns_lock")
            ?.apply { setReferenceCounted(false) }

    private var registrationListener: NsdManager.RegistrationListener? = null
    private var placeholderSocket: ServerSocket? = null
    private var isRegistered = false

    fun start(identity: DeviceIdentity) {
        if (registrationListener != null) return
        val manager = nsdManager
        if (manager == null) {
            onStateChanged(DiscoveryState.Error("NsdManager unavailable on this device."))
            return
        }

        onStateChanged(DiscoveryState.Starting)

        val socket = try {
            ServerSocket(0)
        } catch (ex: Exception) {
            onStateChanged(DiscoveryState.Error("Failed to bind local discovery port: ${ex.message}"))
            return
        }
        placeholderSocket = socket
        val boundPort = socket.localPort

        val serviceInfo = NsdServiceInfo().apply {
            serviceName = "NexLink-${identity.id.take(8)}"
            serviceType = DeviceIdentity.SERVICE_TYPE
            port = boundPort
            identity.toTxtRecords().forEach { (key, value) ->
                setAttribute(key, value)
            }
        }

        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(registeredInfo: NsdServiceInfo) {
                isRegistered = true
                onStateChanged(DiscoveryState.Advertising(registeredInfo.serviceName, boundPort))
            }

            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                cleanupResources()
                onStateChanged(DiscoveryState.Error("mDNS registration failed (code $errorCode)."))
            }

            override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {
                isRegistered = false
                onStateChanged(DiscoveryState.Stopped)
            }

            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                cleanupResources()
                onStateChanged(DiscoveryState.Error("mDNS unregistration failed (code $errorCode)."))
            }
        }

        registrationListener = listener
        try {
            multicastLock?.acquire()
            manager.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (ex: Exception) {
            cleanupResources()
            onStateChanged(DiscoveryState.Error("Unable to register service: ${ex.message}"))
        }
    }

    fun stop() {
        val listener = registrationListener
        val manager = nsdManager
        if (listener != null && manager != null) {
            try {
                manager.unregisterService(listener)
            } catch (_: IllegalArgumentException) {
                // Listener was already unregistered or failed before registration completed.
            }
        }
        cleanupResources()
        if (!isRegistered) {
            onStateChanged(DiscoveryState.Stopped)
        }
    }

    private fun cleanupResources() {
        registrationListener = null
        isRegistered = false
        try {
            placeholderSocket?.close()
        } catch (_: Exception) {
        }
        placeholderSocket = null
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock.release()
            }
        } catch (_: Exception) {
        }
    }
}
