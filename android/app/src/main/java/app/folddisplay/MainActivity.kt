package app.folddisplay

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.Color
import android.os.Bundle
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.view.Gravity
import android.widget.FrameLayout
import android.widget.PopupMenu
import android.widget.TextView

class MainActivity : Activity(), SurfaceHolder.Callback {
    private lateinit var surfaceView: SurfaceView
    private lateinit var hud: TextView
    private var client: Client? = null
    private var showHud = true
    private var lastClip: String? = null
    private val clipboard by lazy { getSystemService(CLIPBOARD_SERVICE) as ClipboardManager }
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
        val panel = intent?.getIntExtra("panel", 0) ?: 0
        if (panel > 0) window.attributes = window.attributes.apply { preferredRefreshRate = panel.toFloat() }
        showHud = intent?.getBooleanExtra("hud", true) ?: true

        surfaceView = SurfaceView(this)
        surfaceView.holder.addCallback(this)
        surfaceView.setOnTouchListener { v, e -> onTouch(v, e); true }
        hud = TextView(this).apply {
            setTextColor(Color.WHITE); setBackgroundColor(0x99000000.toInt())
            textSize = 11f; setPadding(12, 6, 12, 6)
            text = "FoldDisplay: waiting for Mac"
            visibility = if (showHud) View.VISIBLE else View.GONE
        }
        val root = FrameLayout(this)
        root.addView(surfaceView, FrameLayout.LayoutParams(-1, -1))
        root.addView(hud, FrameLayout.LayoutParams(-2, -2))
        val menu = TextView(this).apply {
            text = "⋮"; textSize = 22f; setTextColor(Color.WHITE); setBackgroundColor(0x66000000.toInt()); setPadding(28, 8, 28, 8)
            setOnClickListener { v ->
                PopupMenu(this@MainActivity, v).apply {
                    val mac = client?.macName.orEmpty()
                    this.menu.add(0, 1, 0, if (mac.isEmpty()) "No Mac connected" else "Connected: $mac (USB)").isEnabled = false
                    this.menu.add(0, 2, 1, "Close FoldDisplay")
                    setOnMenuItemClickListener { if (it.itemId == 2) finishAndRemoveTask(); true }
                }.show()
            }
        }
        root.addView(menu, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.END))
        setContentView(root)
        // test aid: `--es cliptest TEXT` copies TEXT on the phone after 3 s (exercises phone -> Mac without a keyboard)
        intent?.getStringExtra("cliptest")?.let { t -> root.postDelayed({ clipboard.setPrimaryClip(ClipData.newPlainText("test", t)) }, 3000) }
    }

    override fun onStart() { super.onStart(); clipboard.addPrimaryClipChangedListener(clipListener) }
    override fun onStop() { clipboard.removePrimaryClipChangedListener(clipListener); super.onStop() }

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
        val hz = display?.refreshRate?.toInt() ?: 60
        client = Client(holder.surface, width, height, hz, intent?.getIntExtra("dec", 5) ?: 5, intent?.getIntExtra("panel", 0) ?: 0) { s -> runOnUiThread { hud.text = s; if (client?.macName?.isNotEmpty() == true) hud.text = s + "\n" + client?.macName } }.also { it.onGone = { runOnUiThread { finishAndRemoveTask() } }; it.onClip = { t -> android.util.Log.i("FoldDisplay", "clip from Mac: ${t.length} chars"); runOnUiThread { lastClip = t; clipboard.setPrimaryClip(ClipData.newPlainText("Mac", t)) } } }.also { it.start() }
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
