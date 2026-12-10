package app.folddisplay

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout

class MainActivity : Activity(), SurfaceHolder.Callback {
    private lateinit var surfaceView: SurfaceView
    private lateinit var startPanel: StartPanel
    private lateinit var handle: View
    private lateinit var sheet: ControlSheet
    private var coach: CoachCard? = null
    private var client: Client? = null
    private var showHandle = true
    private var autoStart = false
    private var connecting = false
    private var lastClip: String? = null
    private val clipboard by lazy { getSystemService(CLIPBOARD_SERVICE) as ClipboardManager }
    private val hideSheet = Runnable { sheet.visibility = View.GONE }

    // Phone copy -> Mac. Only fires while the app is in front (Android blocks background clipboard reads).
    private val clipListener = ClipboardManager.OnPrimaryClipChangedListener {
        val t = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this)?.toString()
        if (!t.isNullOrEmpty() && t != lastClip) { lastClip = t; client?.sendClip(t) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
        window.setDecorFitsSystemWindows(false)
        val panelHz = intent?.getIntExtra("panel", 0) ?: 0
        if (panelHz > 0) window.attributes = window.attributes.apply { preferredRefreshRate = panelHz.toFloat() }
        showHandle = intent?.getBooleanExtra("hud", true) ?: true
        autoStart = intent?.getBooleanExtra("autostart", false) ?: false

        surfaceView = SurfaceView(this)
        surfaceView.holder.addCallback(this)
        surfaceView.setOnTouchListener { v, e -> onTouch(v, e); true }

        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)
        root.addView(surfaceView, FrameLayout.LayoutParams(-1, -1))

        startPanel = StartPanel(this, onConnect = {
            connecting = true; startPanel.render(1, client?.macName.orEmpty(), true); client?.requestStream()
        }, onClose = { finishAndRemoveTask() }, onShare = { shareMacApp() }, onCallMac = { callMac(it) })
        finder = MacFinder(this) { refreshMacs() }
        root.addView(startPanel, FrameLayout.LayoutParams(-1, -1))

        // Thin grab handle at the top while streaming; tap it for the control sheet.
        handle = View(this).apply {
            background = Ui.rounded(this@MainActivity, 0x88FFFFFF.toInt(), 3f)
            visibility = View.GONE
        }
        val handleHit = FrameLayout(this).apply {
            addView(handle, FrameLayout.LayoutParams(Ui.dpi(this@MainActivity, 56f), Ui.dpi(this@MainActivity, 5f), Gravity.CENTER))
            setOnClickListener { toggleSheet() }
        }
        root.addView(handleHit, FrameLayout.LayoutParams(Ui.dpi(this, 160f), Ui.dpi(this, 30f), Gravity.TOP or Gravity.CENTER_HORIZONTAL))
        handleHit.tag = "handle"

        sheet = ControlSheet(this, onDisconnect = {
            sheet.visibility = View.GONE; connecting = false; client?.requestStop()
        }, onClose = { finishAndRemoveTask() }).apply { visibility = View.GONE }
        root.addView(sheet, FrameLayout.LayoutParams(Ui.dpi(this, 320f), -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = Ui.dpi(this@MainActivity, 36f) })

        setContentView(root)
        startPanel.render(0, "", false)
        root.postDelayed({ if (client?.phase == 0 || client == null) { searchSlow = true; startPanel.render(0, "", false, slow = true) } }, 10_000)
        // test aid: `--es cliptest TEXT` copies TEXT on the phone after 3 s (exercises phone -> Mac without a keyboard)
        intent?.getStringExtra("cliptest")?.let { t -> root.postDelayed({ clipboard.setPrimaryClip(ClipData.newPlainText("test", t)) }, 3000) }
        rootRef = root
    }

    private val COACH_ENABLED = false
    private var rootRef: FrameLayout? = null
    private var searchSlow = false
    private lateinit var finder: MacFinder

    private fun refreshMacs() {
        startPanel.macs = finder.macs.map { it.name }
        if (client?.phase == 0 || client == null) startPanel.render(0, "", false, slow = searchSlow)
    }

    /// Ask one Mac from the list to start the display; its tunnel comes up and the usual connect loop takes over.
    private fun callMac(i: Int) {
        val m = finder.macs.getOrNull(i) ?: return
        startPanel.callStatus = "Asking ${m.name}…"; startPanel.render(0, "", false, slow = searchSlow)
        finder.call(m) { r ->
            startPanel.callStatus = when {
                r == "OK" -> "${m.name} is starting. One moment…"
                r == "DENIED" -> "Not allowed on the Mac. Tap again and press Allow there."
                r == "NOPHONE" -> "Plug this phone into ${m.name} with the cable, then tap again."
                else -> "Could not reach ${m.name}. Same Wi-Fi? $r"
            }
            if (client?.phase == 0 || client == null) startPanel.render(0, "", false, slow = searchSlow)
        }
    }

    /// Send the bundled Mac app (a zip) through the share sheet: Quick Share, Drive, mail, anything the Mac can reach.
    private fun shareMacApp() {
        try {
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "application/zip"
                putExtra(Intent.EXTRA_STREAM, android.net.Uri.parse("content://app.folddisplay.share/FoldDisplay-mac.zip"))
                putExtra(Intent.EXTRA_SUBJECT, "FoldDisplay for Mac")
                putExtra(Intent.EXTRA_TEXT, "Unzip, move FoldDisplay to Applications, right-click and Open once, then plug the phone in.")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, "Send the Mac app to").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        } catch (e: Exception) { android.widget.Toast.makeText(this, "Could not share: ${e.message}", android.widget.Toast.LENGTH_LONG).show() }
    }

    private fun toggleSheet() {
        if (sheet.visibility == View.VISIBLE) { sheet.visibility = View.GONE; return }
        refreshSheet()
        sheet.visibility = View.VISIBLE
        sheet.removeCallbacks(hideSheet); sheet.postDelayed(hideSheet, 8000)
    }

    private fun refreshSheet() {
        val c = client ?: return
        sheet.update(c.macName, c.streamInfo, c.statDecodeMs, c.statFps, c.statDropped)
    }

    private fun showPhase(p: Int) {
        val c = client
        if (p != 1) connecting = connecting && p == 1
        startPanel.visibility = if (p == 2) View.GONE else View.VISIBLE
        handle.visibility = if (p == 2 && showHandle) View.VISIBLE else View.GONE
        if (p != 2) { sheet.visibility = View.GONE; coach?.let { rootRef?.removeView(it); coach = null } }
        if (p == 0) { connecting = false; startPanel.render(0, "", false, slow = searchSlow) }
        if (p == 1) { connecting = false; startPanel.render(1, c?.macName.orEmpty(), false) }
        if (p == 2) maybeShowCoach()
    }

    private fun maybeShowCoach() {
        if (!COACH_ENABLED) return   // touch is off by default on the Mac, so the gesture tips would mislead
        val prefs = getSharedPreferences("fd", MODE_PRIVATE)
        if (prefs.getBoolean("coach_done", false) || coach != null) return
        val card = CoachCard(this) { prefs.edit().putBoolean("coach_done", true).apply(); rootRef?.removeView(coach); coach = null }
        coach = card
        rootRef?.addView(card, FrameLayout.LayoutParams(Ui.dpi(this, 340f), -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = Ui.dpi(this@MainActivity, 28f) })
    }

    override fun onStart() { super.onStart(); clipboard.addPrimaryClipChangedListener(clipListener); finder.start() }
    override fun onStop() { clipboard.removePrimaryClipChangedListener(clipListener); finder.stop(); super.onStop() }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) window.insetsController?.apply {
            hide(WindowInsets.Type.systemBars())
            systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) {}

    // The surface size is the pixel size the video has to match, so report that to the Mac.
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        val c = client
        if (c != null) { c.updateScreen(width, height); return }
        // The rate the panel can do, not the rate it runs at right now: an idle screen often sits at 60 and the Mac would never offer 120.
        val d = display
        val hz = d?.supportedModes?.filter { it.physicalWidth == d.mode.physicalWidth && it.physicalHeight == d.mode.physicalHeight }
            ?.maxOfOrNull { Math.round(it.refreshRate) } ?: d?.refreshRate?.toInt() ?: 60
        client = Client(holder.surface, width, height, hz, intent?.getIntExtra("dec", 5) ?: 5, intent?.getIntExtra("panel", 0) ?: 0, autoStart) { _ ->
            runOnUiThread { if (sheet.visibility == View.VISIBLE) refreshSheet() }
        }.also {
            it.onError = { msg -> runOnUiThread { connecting = false; startPanel.render(1, client?.macName.orEmpty(), false, msg) } }
            it.onPhase = { p -> runOnUiThread { showPhase(p) } }
            it.onGone = { runOnUiThread { finishAndRemoveTask() } }
            it.onClip = { t -> android.util.Log.i("FoldDisplay", "clip from Mac: ${t.length} chars"); runOnUiThread { lastClip = t; clipboard.setPrimaryClip(ClipData.newPlainText("Mac", t)) } }
            it.start()
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        client?.shutdown(); client = null
    }

    /** Sends every finger (id, down/move/up) to the Mac; the Mac turns them into clicks, drags, scroll and zoom. */
    private fun onTouch(v: View, e: MotionEvent) {
        val c = client ?: return
        fun pos(i: Int) = Pair((e.getX(i) / v.width * 65535).toInt().coerceIn(0, 65535), (e.getY(i) / v.height * 65535).toInt().coerceIn(0, 65535))
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> { val i = e.actionIndex; val (x, y) = pos(i); c.sendTouch(0, e.getPointerId(i), x, y) }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> { val i = e.actionIndex; val (x, y) = pos(i); c.sendTouch(2, e.getPointerId(i), x, y) }
            MotionEvent.ACTION_MOVE -> for (i in 0 until e.pointerCount) { val (x, y) = pos(i); c.sendTouch(1, e.getPointerId(i), x, y) }
            MotionEvent.ACTION_CANCEL -> for (i in 0 until e.pointerCount) { val (x, y) = pos(i); c.sendTouch(2, e.getPointerId(i), x, y) }
        }
    }
}
