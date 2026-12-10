package app.folddisplay

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID

/** Finds Macs that run FoldDisplay on the same network (Bonjour) and asks one of them to start the display. Only the request goes over the network. */
class MacFinder(private val ctx: Context, private val onChange: () -> Unit) {
    class Mac(val name: String, val host: String, val port: Int)

    private val nsd = ctx.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val ui = Handler(Looper.getMainLooper())
    private val found = LinkedHashMap<String, Mac>()
    private val pending = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var running = false
    private val lock = (ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager).createMulticastLock("folddisplay")

    val macs: List<Mac> get() = synchronized(found) { found.values.toList() }

    private val discovery = object : NsdManager.DiscoveryListener {
        override fun onServiceFound(s: NsdServiceInfo) { synchronized(pending) { pending.add(s) }; next() }
        override fun onServiceLost(s: NsdServiceInfo) { synchronized(found) { found.remove(s.serviceName) }; ui.post(onChange) }
        override fun onDiscoveryStarted(t: String) {}
        override fun onDiscoveryStopped(t: String) {}
        override fun onStartDiscoveryFailed(t: String, e: Int) { running = false }
        override fun onStopDiscoveryFailed(t: String, e: Int) {}
    }

    @Suppress("DEPRECATION")
    private fun next() {
        val s = synchronized(pending) { if (resolving) return; pending.removeFirstOrNull()?.also { resolving = true } } ?: return
        try {
            nsd.resolveService(s, object : NsdManager.ResolveListener {
                override fun onServiceResolved(r: NsdServiceInfo) {
                    val h = r.host?.hostAddress
                    if (h != null) { synchronized(found) { found[r.serviceName] = Mac(r.serviceName, h, r.port) }; ui.post(onChange) }
                    synchronized(pending) { resolving = false }; next()
                }
                override fun onResolveFailed(i: NsdServiceInfo, e: Int) { synchronized(pending) { resolving = false }; next() }
            })
        } catch (_: Exception) { synchronized(pending) { resolving = false } }
    }

    fun start() {
        if (running) return
        running = true
        try { lock.setReferenceCounted(false); lock.acquire() } catch (_: Exception) {}
        try { nsd.discoverServices("_folddisplay._tcp.", NsdManager.PROTOCOL_DNS_SD, discovery) } catch (_: Exception) { running = false }
    }

    fun stop() {
        if (!running) return
        running = false
        try { nsd.stopServiceDiscovery(discovery) } catch (_: Exception) {}
        try { if (lock.isHeld) lock.release() } catch (_: Exception) {}
        synchronized(found) { found.clear() }
    }

    private fun phoneId(): String {
        val p = ctx.getSharedPreferences("fd", Context.MODE_PRIVATE)
        return p.getString("phone_id", null) ?: UUID.randomUUID().toString().also { p.edit().putString("phone_id", it).apply() }
    }

    /** Result: OK (Mac is starting the display), DENIED (the person said no on the Mac), NOPHONE (cable not plugged in), or an error text. */
    fun call(mac: Mac, done: (String) -> Unit) {
        Thread {
            val r = try {
                Socket().use { s ->
                    s.connect(InetSocketAddress(mac.host, mac.port), 4000)
                    s.soTimeout = 75_000   // the Mac may be waiting for a person to press Allow
                    s.getOutputStream().apply { write("CALL ${phoneId()} ${android.os.Build.MODEL}\n".toByteArray()); flush() }
                    s.getInputStream().bufferedReader().readLine() ?: "ERROR"
                }
            } catch (e: Exception) { "ERROR ${e.message ?: ""}".trim() }
            ui.post { done(r) }
        }.start()
    }
}
