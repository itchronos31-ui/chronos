package com.chronos.chronos_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Talks to the clock over its setup network (see lib/clock_wifi.dart). Only these requests use
 * that network, so the rest of the app keeps its normal internet connection.
 *
 * Android 10+ joins the setup network from inside the app. Older versions can't, so there the
 * person joins it in the phone's Wi-Fi settings first.
 */
class ClockWifi(context: Context) {
    private val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var pending: MethodChannel.Result? = null
    private var network: Network? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "connect" -> connect(call.argument("ssid")!!, call.argument("password")!!, result)
            "request" -> request(call.argument("path")!!, call.argument("body"), result)
            "disconnect" -> {
                disconnect()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun connect(ssid: String, password: String, result: MethodChannel.Result) {
        disconnect()
        pending = result
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                request.setNetworkSpecifier(
                    WifiNetworkSpecifier.Builder().setSsid(ssid).setWpa2Passphrase(password).build()
                )
            }
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(n: Network) = onMain(this) {
                    network = n
                    pending?.success(null)
                    pending = null
                }

                override fun onLost(n: Network) = onMain(this) {
                    if (network == n) network = null
                }

                override fun onUnavailable() = onMain(this) { fail() }
            }
            callback = cb
            cm.requestNetwork(request.build(), cb)
            main.postDelayed({ if (callback === cb && network == null) fail() }, TIMEOUT_MS)
        } catch (e: Exception) { // e.g. a password Android refuses
            fail()
        }
    }

    /** Runs on the main thread, and only if [cb] is still the current request. */
    private fun onMain(cb: ConnectivityManager.NetworkCallback, action: () -> Unit) {
        main.post { if (callback === cb) action() }
    }

    private fun fail() {
        pending?.error("not_found", "Could not join the setup network", null)
        pending = null
        disconnect()
    }

    private fun request(path: String, body: String?, result: MethodChannel.Result) {
        val n = network ?: return result.error("disconnected", "Not connected to the clock", null)
        thread {
            try {
                val c = n.openConnection(URL("http://192.168.4.1$path")) as HttpURLConnection
                c.connectTimeout = 5000
                c.readTimeout = 15000
                if (body != null) {
                    c.requestMethod = "POST"
                    c.doOutput = true
                    c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                    c.outputStream.use { it.write(body.toByteArray()) }
                }
                val code = c.responseCode
                val text = if (code == 200) c.inputStream.bufferedReader().readText() else ""
                c.disconnect()
                main.post {
                    if (code == 200) result.success(text)
                    else result.error("http", "The clock answered $code", null)
                }
            } catch (e: Exception) {
                main.post { result.error("io", "The clock did not answer", null) }
            }
        }
    }

    fun disconnect() {
        pending?.error("cancelled", "Cancelled", null)
        pending = null
        callback?.let { runCatching { cm.unregisterNetworkCallback(it) } }
        callback = null
        network = null
    }

    private companion object {
        const val TIMEOUT_MS = 90_000L
    }
}
