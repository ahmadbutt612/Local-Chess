package com.localchess.local_chess

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.SoundPool
import android.net.ConnectivityManager
import android.net.LinkAddress
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import com.google.zxing.integration.android.IntentIntegrator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress

/**
 * Tiny native bridge (no Flutter plugins needed):
 *  - filesDir / cacheDir / nativeLibDir: app folders (Stockfish lives in nativeLibDir)
 *  - keepScreenOn: keep the display awake during a game
 *  - multicastLock: lets the Wi-Fi chip deliver UDP broadcasts (game discovery)
 *  - loadSound / playSound: low-latency move sounds through SoundPool
 *  - prepareNetwork: send the app's traffic over Wi-Fi when that Wi-Fi has no
 *    internet (a phone hotspot with mobile data off). Otherwise Android routes
 *    everything over mobile data and the other player can't be reached.
 *  - canInstallApks / openInstallSettings / installApk: in-app updates
 *  - scanQr: camera QR scanner (zxing, works offline)
 *  - initialLink + "onLink" events: localchess://join links
 *  - share / saveDocument / openDocument: PGN export and import
 */
class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var soundPool: SoundPool? = null
    private val sounds = HashMap<String, Int>()
    private var boundNetwork: Network? = null
    private var networkGeneration = 0
    private var channel: MethodChannel? = null
    private var pendingLink: String? = null
    private var pendingScan: MethodChannel.Result? = null
    private var pendingSave: MethodChannel.Result? = null
    private var pendingSaveText: String? = null
    private var pendingOpen: MethodChannel.Result? = null

    companion object {
        private const val REQ_SAVE = 7101
        private const val REQ_OPEN = 7102
        private const val MAX_OPEN_BYTES = 10 * 1024 * 1024
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) pendingLink = linkFrom(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val link = linkFrom(intent) ?: return
        val ch = channel
        if (ch != null) ch.invokeMethod("onLink", link) else pendingLink = link
    }

    private fun linkFrom(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        return if (data.scheme == "localchess") data.toString() else null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "localchess/native")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "filesDir" -> result.success(filesDir.absolutePath)
                    "cacheDir" -> result.success(cacheDir.absolutePath)
                    "nativeLibDir" -> result.success(applicationInfo.nativeLibraryDir)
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
                    "initialLink" -> {
                        result.success(pendingLink)
                        pendingLink = null
                    }
                    "canInstallApks" -> {
                        result.success(
                            Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                                packageManager.canRequestPackageInstalls()
                        )
                    }
                    "openInstallSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                )
                            )
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        val file = File(call.arguments as String)
                        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                        val intent = Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    }
                    "scanQr" -> {
                        pendingScan?.success(null)
                        pendingScan = result
                        IntentIntegrator(this)
                            .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                            .setPrompt("Scan the QR code on the host's screen")
                            .setBeepEnabled(false)
                            .setOrientationLocked(false)
                            .initiateScan()
                    }
                    "share" -> {
                        share(
                            call.argument<String>("text") ?: "",
                            call.argument<String>("subject"),
                            call.argument<String>("fileName")
                        )
                        result.success(null)
                    }
                    "saveDocument" -> {
                        pendingSave?.success(false)
                        pendingSave = result
                        pendingSaveText = call.argument<String>("text") ?: ""
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType(call.argument<String>("mime") ?: "application/x-chess-pgn")
                            .putExtra(Intent.EXTRA_TITLE, call.argument<String>("fileName") ?: "game.pgn")
                        startActivityForResult(intent, REQ_SAVE)
                    }
                    "openDocument" -> {
                        pendingOpen?.success(null)
                        pendingOpen = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("*/*")
                        startActivityForResult(intent, REQ_OPEN)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("native", e.message, null)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val scan = IntentIntegrator.parseActivityResult(requestCode, resultCode, data)
        if (scan != null) {
            pendingScan?.success(scan.contents)
            pendingScan = null
            return
        }
        when (requestCode) {
            REQ_SAVE -> {
                val res = pendingSave
                val text = pendingSaveText
                pendingSave = null
                pendingSaveText = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null || text == null) {
                    res?.success(false)
                    return
                }
                try {
                    contentResolver.openOutputStream(uri, "wt")?.use { it.write(text.toByteArray()) }
                    res?.success(true)
                } catch (e: Exception) {
                    res?.error("save", e.message, null)
                }
            }
            REQ_OPEN -> {
                val res = pendingOpen
                pendingOpen = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    res?.success(null)
                    return
                }
                try {
                    val bytes = contentResolver.openInputStream(uri)?.use { input ->
                        val buf = java.io.ByteArrayOutputStream()
                        val chunk = ByteArray(64 * 1024)
                        while (true) {
                            val n = input.read(chunk)
                            if (n < 0) break
                            buf.write(chunk, 0, n)
                            if (buf.size() > MAX_OPEN_BYTES) throw Exception("File is too large")
                        }
                        buf.toByteArray()
                    }
                    res?.success(bytes?.toString(Charsets.UTF_8))
                } catch (e: Exception) {
                    res?.error("open", e.message, null)
                }
            }
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
    }

    private fun share(text: String, subject: String?, fileName: String?) {
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain")
        intent.putExtra(Intent.EXTRA_TEXT, text)
        if (subject != null) intent.putExtra(Intent.EXTRA_SUBJECT, subject)
        if (fileName != null) {
            val dir = File(cacheDir, "exports").apply { mkdirs() }
            val file = File(dir, fileName)
            file.writeText(text)
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            intent.putExtra(Intent.EXTRA_STREAM, uri)
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, subject ?: "Share"))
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
        channel = null
        super.onDestroy()
    }
}
