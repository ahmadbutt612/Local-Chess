package com.localchess.local_chess

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.net.ConnectivityManager
import android.net.LinkAddress
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress

/**
 * Tiny native bridge (no Flutter plugins needed):
 *  - filesDir: where settings.json lives
 *  - keepScreenOn: keep the display awake during a game
 *  - multicastLock: lets the Wi-Fi chip deliver UDP broadcasts (game discovery)
 *  - loadSound / playSound: low-latency move sounds through SoundPool
 *  - prepareNetwork: send the app's traffic over Wi-Fi when that Wi-Fi has no
 *    internet (a phone hotspot with mobile data off). Otherwise Android routes
 *    everything over mobile data and the other player can't be reached.
 */
class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var soundPool: SoundPool? = null
    private val sounds = HashMap<String, Int>()
    private var boundNetwork: Network? = null
    private var networkGeneration = 0

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "localchess/native")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "filesDir" -> result.success(filesDir.absolutePath)
                        "keepScreenOn" -> {
                            if (call.arguments as Boolean) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(null)
                        }
                        "multicastLock" -> {
                            setMulticastLock(call.arguments as Boolean)
                            result.success(null)
                        }
                        "prepareNetwork" -> {
                            result.success(prepareNetwork(call.arguments as String?))
                        }
                        "loadSound" -> {
                            val name = call.argument<String>("name")!!
                            val bytes = call.argument<ByteArray>("bytes")!!
                            val file = File(cacheDir, "snd_$name.wav")
                            file.writeBytes(bytes)
                            sounds[name] = pool().load(file.absolutePath, 1)
                            result.success(null)
                        }
                        "playSound" -> {
                            val id = sounds[call.arguments as String]
                            if (id != null) pool().play(id, 1f, 1f, 1, 0, 1f)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("native", e.message, null)
                }
            }
    }

    /**
     * Android sends an app's traffic through its "default" network. When the
     * Wi-Fi has no internet (e.g. a phone hotspot whose mobile data is off)
     * and this phone has mobile data on, the default is mobile data, so
     * packets meant for the other player on the Wi-Fi never reach them.
     * Binding the process to the Wi-Fi network fixes that. It is only done
     * when the Wi-Fi is NOT already the default, so normal setups are untouched.
     *
     * [target]: the IP about to be connected to, if known. Then the Wi-Fi or
     * Ethernet network whose subnet contains it is used, or none if no such
     * network exists (e.g. the target is a client of this phone's own hotspot,
     * which Android already routes correctly when unbound).
     *
     * Returns a generation number that changes whenever the binding changes,
     * so Dart knows to recreate sockets opened under the old binding.
     */
    @Suppress("DEPRECATION")
    private fun prepareNetwork(target: String?): Map<String, Any?> {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return mapOf("generation" to networkGeneration, "bound" to false)
        val active = cm.activeNetwork
        val targetBytes = target?.let { parseIpv4(it) }
        var lan: Network? = null
        for (n in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(n) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
            val isLan = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            if (!isLan) continue
            val lp = cm.getLinkProperties(n) ?: continue
            if (targetBytes != null) {
                if (lp.linkAddresses.any { inSubnet(targetBytes, it) }) {
                    lan = n
                    break
                }
            } else if (lan == null && lp.linkAddresses.any { it.address is Inet4Address }) {
                lan = n
            }
        }
        val desired = if (lan != null && lan != active) lan else null
        if (desired != boundNetwork) {
            val ok = cm.bindProcessToNetwork(desired)
            val now = if (ok) desired else boundNetwork
            if (now != boundNetwork) {
                boundNetwork = now
                networkGeneration++
            }
        }
        return mapOf("generation" to networkGeneration, "bound" to (boundNetwork != null))
    }

    private fun parseIpv4(s: String): ByteArray? {
        val t = s.trim()
        if (!Regex("^\\d{1,3}(\\.\\d{1,3}){3}$").matches(t)) return null
        return try {
            (InetAddress.getByName(t) as? Inet4Address)?.address
        } catch (e: Exception) {
            null
        }
    }

    private fun inSubnet(target: ByteArray, la: LinkAddress): Boolean {
        val own = (la.address as? Inet4Address)?.address ?: return false
        val bits = la.prefixLength.coerceIn(0, 32)
        for (i in 0 until bits) {
            val shift = 7 - (i % 8)
            val x = (target[i / 8].toInt() shr shift) and 1
            val y = (own[i / 8].toInt() shr shift) and 1
            if (x != y) return false
        }
        return true
    }

    private fun pool(): SoundPool {
        soundPool?.let { return it }
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_GAME)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val p = SoundPool.Builder().setMaxStreams(4).setAudioAttributes(attrs).build()
        soundPool = p
        return p
    }

    private fun setMulticastLock(on: Boolean) {
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        if (on) {
            if (multicastLock == null) {
                multicastLock = wifi.createMulticastLock("localchess").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        } else {
            multicastLock?.release()
            multicastLock = null
        }
    }

    override fun onDestroy() {
        multicastLock?.release()
        multicastLock = null
        soundPool?.release()
        soundPool = null
        super.onDestroy()
    }
}
