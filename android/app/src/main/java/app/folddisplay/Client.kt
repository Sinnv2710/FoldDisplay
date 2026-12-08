package app.folddisplay

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Process
import android.os.SystemClock
import android.view.Surface
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket

/** Wire protocol shared with the Mac host. Every message: u8 type, u32 length (big endian), payload. */
object Wire {
    const val PORT = 27183
    const val HELLO = 1   // phone -> mac: u16 width, u16 height, u16 hz
    const val CONFIG = 2  // mac -> phone: u8 codec(1=h264), u16 width, u16 height, u8 fps
    const val VIDEO = 3   // mac -> phone: i64 captureUs, u8 flags(bit0 = key), Annex-B access unit
    const val ACK = 4     // phone -> mac: i64 captureUs of the frame just rendered
    const val TOUCH = 5   // phone -> mac: u8 action(0 down,1 move,2 up), u8 id, u16 x, u16 y (0..65535)
    const val KEYREQ = 6  // phone -> mac: empty
    const val PING = 7    // both ways: i64, echoed back unchanged
    const val CLIP = 8    // both ways: UTF-8 clipboard text, max 64 KB
    const val START = 9   // phone -> mac: begin streaming (the Connect button)
    const val STOP = 10   // phone -> mac: stop streaming, keep the link
    const val ERROR = 12  // mac -> phone: UTF-8 text, why Connect did not work
    const val READY = 11  // mac -> phone: host is there and idle; payload = Mac name (UTF-8)
}

/**
 * Connects to the Mac host through `adb reverse`, decodes the H.264 stream with a low-latency
 * MediaCodec and renders every decoded frame immediately (no vsync wait, newest frame wins).
 */
class Client(
    private val surface: Surface,
    screenW: Int,
    screenH: Int,
    private val hz: Int,
    private val variant: Int,
    private val panelHz: Int,
    private val autoStart: Boolean,
    private val onStatus: (String) -> Unit,
) : Thread("fd-client") {

    @Volatile private var running = true
    /** Called once when the Mac connection is gone for good (cable out, host quit): the activity closes instead of showing a frozen picture. */
    /** Name of the Mac that is streaming to this phone (empty until connected). */
    @Volatile var macName = ""
    @Volatile var streamInfo = ""
    @Volatile var statFps = 0.0
    @Volatile var statDecodeMs = 0.0
    @Volatile var statDropped = 0
    /** 0 = no host yet, 1 = host found and idle (show the Connect button), 2 = streaming. */
    @Volatile var phase = 0
    @Volatile var onError: (String) -> Unit = {}
    @Volatile var onPhase: (Int) -> Unit = {}
    private var autoSent = false
    private fun changePhase(p: Int) { if (phase != p) { phase = p; onPhase(p) } }

    /** The Connect button: ask the Mac to create the display and start streaming. */
    fun requestStream() { try { send(Wire.START) {} } catch (_: Exception) {} }
    /** Stop streaming but keep the link, so the button comes back. */
    fun requestStop() { try { send(Wire.STOP) {} } catch (_: Exception) {} }
    @Volatile var onGone: () -> Unit = {}
    /** Text copied on the Mac. */
    @Volatile var onClip: (String) -> Unit = {}
    private val startedAt = SystemClock.elapsedRealtime()
    @Volatile private var connectedOnce = false
    @Volatile private var screenW = screenW
    @Volatile private var screenH = screenH
    @Volatile private var socket: Socket? = null
    private var out: DataOutputStream? = null
    private val outLock = Any()

    private var codec: MediaCodec? = null
    private var outThread: Thread? = null
    private var waitKey = true
    private var rx = ByteArray(1 shl 20)
    private val queuedAt = HashMap<Long, Long>()

    // stats, written from two threads, read once a second
    private val lock = Any()
    private var frames = 0
    private var bytes = 0L
    private var dropped = 0
    private var decodeNsSum = 0L
    private var decoded = 0
    private var lastReport = SystemClock.elapsedRealtime()
    @Volatile private var status = "connecting"
    @Volatile private var decoderName = ""

    fun shutdown() {
        running = false
        try { socket?.close() } catch (_: Exception) {}
    }

    /** Rotation or fold change: tell the Mac the new size so it rebuilds the virtual display. */
    fun updateScreen(w: Int, h: Int) {
        if (w == screenW && h == screenH) return
        screenW = w; screenH = h
        try { send(Wire.HELLO) { it.writeShort(w); it.writeShort(h); it.writeShort(hz); it.write(android.os.Build.MODEL.toByteArray()) } } catch (_: Exception) {}
    }

    fun sendClip(text: String) {
        val b = text.toByteArray(Charsets.UTF_8)
        if (b.size > 64 * 1024) return
        try { send(Wire.CLIP) { it.write(b) } } catch (_: Exception) {}
    }

    fun sendTouch(action: Int, id: Int, x: Int, y: Int) {
        val o = out ?: return
        try {
            synchronized(outLock) {
                o.writeByte(Wire.TOUCH); o.writeInt(6)
                o.writeByte(action); o.writeByte(id); o.writeShort(x); o.writeShort(y)
                o.flush()
            }
        } catch (_: Exception) {}
    }

    override fun run() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY)
        while (running) {
            try { session() } catch (e: Exception) { status = if (connectedOnce) "Mac disconnected" else "No FoldDisplay host found" }
            stopDecoder()
            changePhase(0)
            onStatus(status)
            // Lost the Mac after being connected: quit instead of freezing the screen. Never connected: keep waiting (the screen says why).
            if (running && connectedOnce) { running = false; onGone() }
            if (running) SystemClock.sleep(500)
        }
    }

    private fun session() {
        macName = ""
        val s = Socket()
        socket = s
        s.tcpNoDelay = true
        s.connect(InetSocketAddress("127.0.0.1", Wire.PORT), 1000)
        val inp = DataInputStream(s.getInputStream().buffered(1 shl 16))
        out = DataOutputStream(s.getOutputStream().buffered(1 shl 12))
        send(Wire.HELLO) { it.writeShort(screenW); it.writeShort(screenH); it.writeShort(hz); it.write(android.os.Build.MODEL.toByteArray()) }
        status = "connected"
        connectedOnce = true
        waitKey = true
        while (running) {
            val type = inp.readUnsignedByte()
            val len = inp.readInt()
            when (type) {
                Wire.CONFIG -> {
                    val codecId = inp.readUnsignedByte()
                    val w = inp.readUnsignedShort(); val h = inp.readUnsignedShort(); val fps = inp.readUnsignedByte()
                    if (len > 6) { val nb = ByteArray(len - 6); inp.readFully(nb); macName = String(nb, Charsets.UTF_8) }
                    startDecoder(w, h, fps, codecId == 2)
                    status = "streaming ${w}x$h@$fps" + if (codecId == 2) " HEVC" else ""
                    streamInfo = "$w × $h · $fps fps" + if (codecId == 2) " · HEVC" else ""
                    changePhase(2)
                }
                Wire.VIDEO -> {
                    val n = len - 9
                    val pts = inp.readLong(); val flags = inp.readUnsignedByte()
                    if (n > rx.size) rx = ByteArray(n * 2)
                    inp.readFully(rx, 0, n)
                    feed(pts, flags and 1 != 0, n)
                }
                Wire.PING -> { val v = inp.readLong(); try { send(Wire.PING) { it.writeLong(v) } } catch (_: Exception) {} }
                Wire.ERROR -> { val b = ByteArray(len); inp.readFully(b); onError(String(b, Charsets.UTF_8)) }
                Wire.READY -> {
                    val b = ByteArray(len); inp.readFully(b); macName = String(b, Charsets.UTF_8)
                    stopDecoder(); status = "ready"; changePhase(1)
                    if (autoStart && !autoSent) { autoSent = true; requestStream() }
                }
                Wire.CLIP -> { val b = ByteArray(len); inp.readFully(b); onClip(String(b, Charsets.UTF_8)) }
                else -> inp.skipBytes(len)
            }
            report()
        }
    }

    private fun send(type: Int, body: (DataOutputStream) -> Unit) {
        val o = out ?: return
        val tmp = java.io.ByteArrayOutputStream()
        body(DataOutputStream(tmp))
        synchronized(outLock) {
            o.writeByte(type); o.writeInt(tmp.size()); o.write(tmp.toByteArray()); o.flush()
        }
    }

    private fun startDecoder(w: Int, h: Int, fps: Int, hevc: Boolean) {
        stopDecoder()
        val mime = if (hevc) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
        val fmt = MediaFormat.createVideoFormat(mime, w, h)
        fmt.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        fmt.setInteger(MediaFormat.KEY_PRIORITY, 0)          // realtime
        fmt.setInteger(MediaFormat.KEY_OPERATING_RATE, fps)
        // Decoder experiments (intent extra "dec"): 0 plain, 1 + Qualcomm low-latency key,
        // 2 explicit c2 low_latency component, 3 explicit OMX low_latency component + key.
        if (variant == 1 || variant == 3) fmt.setInteger("vendor.qti-ext-dec-low-latency.enable", 1)
        if (variant == 4 || variant == 5) { fmt.setInteger("vendor.qti-ext-dec-low-latency.enable", 1); fmt.setInteger("vendor.qti-ext-dec-picture-order.enable", 1) }
        val kind = if (hevc) "hevc" else "avc"
        val name = when (variant) { 2, 4 -> "c2.qti.$kind.decoder.low_latency"; 3, 5 -> "OMX.qcom.video.decoder.$kind.low_latency"; else -> null }
        val c = try { if (name != null) MediaCodec.createByCodecName(name) else MediaCodec.createDecoderByType(mime) }
                catch (_: Exception) { MediaCodec.createDecoderByType(mime) }
        decoderName = c.name
        c.configure(fmt, surface, null, 0)
        c.start()
        try {
            if (panelHz > 0) surface.setFrameRate(panelHz.toFloat(), Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            else surface.setFrameRate(fps.toFloat(), Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
        } catch (_: Exception) {}
        codec = c
        waitKey = true
        outThread = Thread({ drain(c) }, "fd-drain").also { it.start() }
    }

    private fun stopDecoder() {
        val c = codec ?: return
        codec = null
        try { c.stop() } catch (_: Exception) {}
        try { c.release() } catch (_: Exception) {}
        outThread?.join(500)
        outThread = null
        synchronized(queuedAt) { queuedAt.clear() }
    }

    private fun feed(pts: Long, key: Boolean, n: Int) {
        val c = codec ?: return
        if (waitKey && !key) return
        val i = c.dequeueInputBuffer(5000)
        if (i < 0) { // decoder is behind: drop, then wait for the next key frame
            synchronized(lock) { dropped++ }
            waitKey = true
            try { send(Wire.KEYREQ) {} } catch (_: Exception) {}
            return
        }
        if (key) waitKey = false
        c.getInputBuffer(i)!!.apply { clear(); put(rx, 0, n) }
        synchronized(queuedAt) { queuedAt[pts] = SystemClock.elapsedRealtimeNanos() }
        c.queueInputBuffer(i, 0, n, pts, 0)
        synchronized(lock) { frames++; bytes += n }
    }

    private fun drain(c: MediaCodec) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY)
        val info = MediaCodec.BufferInfo()
        try {
            while (running && codec === c) {
                val i = c.dequeueOutputBuffer(info, 10_000)
                if (i < 0) continue
                c.releaseOutputBuffer(i, true)   // render now
                val t0 = synchronized(queuedAt) { queuedAt.remove(info.presentationTimeUs) }
                if (t0 != null) synchronized(lock) { decodeNsSum += SystemClock.elapsedRealtimeNanos() - t0; decoded++ }
                try { send(Wire.ACK) { it.writeLong(info.presentationTimeUs) } } catch (_: Exception) {}
            }
        } catch (_: Exception) {}
    }

    private fun report() {
        val now = SystemClock.elapsedRealtime()
        if (now - lastReport < 1000) return
        val dt = (now - lastReport) / 1000.0
        lastReport = now
        val msg: String
        synchronized(lock) {
            val dec = if (decoded > 0) decodeNsSum / decoded / 1e6 else 0.0
            statFps = frames / dt; statDecodeMs = dec; statDropped = dropped
            msg = String.format("%s [%s v%d p%d]\n%.0f fps  %.1f Mbps  decode %.1f ms  dropped %d", status, decoderName, variant, panelHz, frames / dt, bytes * 8 / dt / 1e6, dec, dropped)
            frames = 0; bytes = 0; decodeNsSum = 0; decoded = 0
        }
        onStatus(msg)
    }
}
