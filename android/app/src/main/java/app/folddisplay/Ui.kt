package app.folddisplay

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.animation.LinearInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/** Design tokens and small view helpers. See docs/ui-design.html. */
object Ui {
    const val INK = 0xFF0B0F14.toInt()
    const val S1 = 0xFF121922.toInt()
    const val S2 = 0xFF1A2330.toInt()
    const val LINE = 0xFF243040.toInt()
    const val TX = 0xFFE8EEF4.toInt()
    const val MU = 0xFF8A98A8.toInt()
    const val AC = 0xFF5EEAD4.toInt()
    const val ON_AC = 0xFF04201C.toInt()
    const val BAD = 0xFFF87171.toInt()

    fun dp(c: Context, v: Float) = v * c.resources.displayMetrics.density
    fun dpi(c: Context, v: Float) = dp(c, v).toInt()

    fun rounded(c: Context, fill: Int, radiusDp: Float, stroke: Int = 0, strokeDp: Float = 1f) = GradientDrawable().apply {
        setColor(fill); cornerRadius = dp(c, radiusDp)
        if (stroke != 0) setStroke(dpi(c, strokeDp).coerceAtLeast(1), stroke)
    }

    fun text(c: Context, s: String, sp: Float, color: Int, weight: String = "sans-serif", center: Boolean = true) = TextView(c).apply {
        text = s; textSize = sp; setTextColor(color); typeface = Typeface.create(weight, Typeface.NORMAL)
        if (center) gravity = Gravity.CENTER
    }

    fun title(c: Context, s: String) = text(c, s, 24f, TX, "sans-serif-medium")
    fun sub(c: Context, s: String) = text(c, s, 14f, MU).apply { setLineSpacing(0f, 1.15f) }
    fun kicker(c: Context, s: String) = text(c, s.uppercase(), 11f, AC, "sans-serif-medium").apply { letterSpacing = 0.16f }

    /** Primary = filled accent pill; secondary = quiet text button; danger = red text on a card. */
    fun button(c: Context, label: String, kind: String, onClick: () -> Unit) = TextView(c).apply {
        text = label; gravity = Gravity.CENTER; typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        when (kind) {
            "primary" -> { textSize = 16f; setTextColor(ON_AC); background = rounded(c, AC, 40f); setPadding(dpi(c, 40f), dpi(c, 14f), dpi(c, 40f), dpi(c, 14f)) }
            "danger" -> { textSize = 14f; setTextColor(BAD); background = rounded(c, S2, 12f, LINE); setPadding(dpi(c, 16f), dpi(c, 10f), dpi(c, 16f), dpi(c, 10f)) }
            "card" -> { textSize = 14f; setTextColor(TX); background = rounded(c, S2, 12f, LINE); setPadding(dpi(c, 16f), dpi(c, 10f), dpi(c, 16f), dpi(c, 10f)) }
            else -> { textSize = 14f; setTextColor(MU); setPadding(dpi(c, 16f), dpi(c, 10f), dpi(c, 16f), dpi(c, 10f)) }
        }
        setOnClickListener { onClick() }
    }

    fun chip(c: Context, s: String, ok: Boolean) = TextView(c).apply {
        text = if (ok) "●  $s" else s; textSize = 11f; typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        setTextColor(if (ok) AC else MU)
        background = rounded(c, S1, 20f, if (ok) 0x552DD4BF else LINE)
        setPadding(dpi(c, 10f), dpi(c, 3f), dpi(c, 10f), dpi(c, 3f))
    }

    fun space(c: Context, hDp: Float) = View(c).apply { layoutParams = LinearLayout.LayoutParams(1, dpi(c, hDp)) }
}

/** A view that animates only while it is on screen. */
abstract class LoopView(c: Context, private val ms: Long) : View(c) {
    protected var t = 0f
    private val anim = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = ms; repeatCount = ValueAnimator.INFINITE; interpolator = LinearInterpolator()
        addUpdateListener { t = it.animatedValue as Float; invalidate() }
    }
    override fun onAttachedToWindow() { super.onAttachedToWindow(); anim.start() }
    override fun onDetachedFromWindow() { anim.cancel(); super.onDetachedFromWindow() }
}

/** Mac and Fold drawn side by side, joined by a cable. `linked` = teal and moving dashes. */
class LinkView(c: Context, private val linked: Boolean) : LoopView(c, 1000) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(Ui.dpi(context, 230f), Ui.dpi(context, 90f))

    override fun onDraw(cv: Canvas) {
        val d = Ui.dp(context, 1f)
        val col = if (linked) Ui.AC else Ui.MU
        p.color = col; p.strokeWidth = 2.2f * d
        val cy = height / 2f
        // Mac: screen + base
        val mac = RectF(0f + 4 * d, cy - 28 * d, 82 * d, cy + 20 * d)
        cv.drawRoundRect(mac, 7 * d, 7 * d, p)
        cv.drawRoundRect(RectF(mac.left - 8 * d, cy + 26 * d, mac.right + 8 * d, cy + 30 * d), 3 * d, 3 * d, p.apply { style = Paint.Style.FILL }.also { it.color = col })
        p.style = Paint.Style.STROKE
        // Fold: inner screen with the hinge line
        val ph = RectF(width - 54 * d, cy - 24 * d, width - 4 * d, cy + 20 * d)
        p.color = col; cv.drawRoundRect(ph, 9 * d, 9 * d, p)
        p.strokeWidth = 1.2f * d; p.color = if (linked) 0x885EEAD4.toInt() else Ui.LINE
        cv.drawLine(ph.centerX(), ph.top + 5 * d, ph.centerX(), ph.bottom - 5 * d, p)
        // cable
        p.strokeWidth = 2.2f * d; p.color = if (linked) Ui.AC else Ui.LINE
        p.pathEffect = DashPathEffect(floatArrayOf(5 * d, 4 * d), if (linked) -t * 9 * d else 0f)
        cv.drawLine(mac.right + 12 * d, cy, ph.left - 8 * d, cy, p)
        p.pathEffect = null
    }
}

/** Two rings pulsing outwards: "looking". */
class RadarView(c: Context) : LoopView(c, 2200) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(Ui.dpi(context, 120f), Ui.dpi(context, 120f))

    override fun onDraw(cv: Canvas) {
        val d = Ui.dp(context, 1f)
        val cx = width / 2f; val cy = height / 2f
        p.strokeWidth = 2f * d; p.color = Ui.LINE
        cv.drawCircle(cx, cy, 22 * d, p)
        p.style = Paint.Style.FILL; p.color = Ui.AC; cv.drawCircle(cx, cy, 5 * d, p); p.style = Paint.Style.STROKE
        for (i in 0..1) {
            val q = (t + i * 0.5f) % 1f
            p.color = Ui.AC; p.alpha = ((1f - q) * 200).toInt()
            cv.drawCircle(cx, cy, (14 + 46 * q) * d, p)
        }
        p.alpha = 255
    }
}

/** Small spinner. */
class RingView(c: Context) : LoopView(c, 900) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(Ui.dpi(context, 40f), Ui.dpi(context, 40f))

    override fun onDraw(cv: Canvas) {
        val d = Ui.dp(context, 1f)
        val r = RectF(5 * d, 5 * d, width - 5 * d, height - 5 * d)
        p.strokeWidth = 3.5f * d; p.color = Ui.LINE; cv.drawArc(r, 0f, 360f, false, p)
        p.color = Ui.AC; cv.drawArc(r, t * 360f, 100f, false, p)
    }
}

/** The start screen: what the phone sees and the one thing to press. */
class StartPanel(c: Context, private val onConnect: () -> Unit, private val onClose: () -> Unit, private val onShare: () -> Unit = {}, private val onCallMac: (Int) -> Unit = {}) : FrameLayout(c) {
    /** Macs on the network that answered, and what happened when one was asked. */
    var macs: List<String> = emptyList()
    var callStatus = ""
    private fun macList(add: (View, Float) -> Unit) {
        if (macs.isEmpty() && callStatus.isEmpty()) return
        val c = context
        if (macs.isNotEmpty()) add(Ui.sub(c, "Macs on this network. Tap one to start."), 16f)
        macs.forEachIndexed { i, n -> add(Ui.button(c, n, "card") { onCallMac(i) }, 8f) }
        if (callStatus.isNotEmpty()) add(Ui.text(c, callStatus, 13f, if (callStatus.startsWith("Could not") || callStatus.startsWith("Not allowed") || callStatus.startsWith("Plug")) Ui.BAD else Ui.AC), 10f)
    }
    private val col = LinearLayout(c).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL }

    init {
        setBackgroundColor(Ui.INK)
        val maxW = Ui.dpi(c, 560f)
        addView(col, LayoutParams(maxW, LayoutParams.WRAP_CONTENT, Gravity.CENTER))
    }

    private fun step(n: Int, s: String) = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
        addView(Ui.text(context, "$n", 11f, Ui.AC, "sans-serif-medium").apply {
            background = Ui.rounded(context, Ui.S1, 20f, Ui.LINE); layoutParams = LinearLayout.LayoutParams(Ui.dpi(context, 24f), Ui.dpi(context, 24f)).apply { rightMargin = Ui.dpi(context, 12f) }
        })
        addView(Ui.text(context, s, 14f, Ui.MU, center = false))
        setPadding(0, Ui.dpi(context, 5f), 0, Ui.dpi(context, 5f))
    }

    /** phase 0 = looking, 1 = found. `connecting` after the button was pressed. */
    fun render(phase: Int, mac: String, connecting: Boolean, error: String = "", slow: Boolean = false) {
        val c = context
        col.removeAllViews()
        fun add(v: View, topDp: Float = 0f) { col.addView(v, LinearLayout.LayoutParams(-2, -2).apply { topMargin = Ui.dpi(c, topDp); gravity = Gravity.CENTER_HORIZONTAL }) }
        if (phase == 0 && slow) {   // searched for a while: probably no FoldDisplay on the Mac yet
            add(RadarView(c))
            add(Ui.kicker(c, "Still looking"), 4f)
            add(Ui.title(c, "No Mac found yet"), 8f)
            macList(::add)
            add(LinearLayout(c).apply {
                orientation = LinearLayout.VERTICAL
                addView(step(1, "Put FoldDisplay on the Mac (button below)"))
                addView(step(2, "Open it there and allow the two permissions"))
                addView(step(3, "Allow USB debugging here when asked"))
            }, 16f)
            add(Ui.button(c, "Send the Mac app", "primary", onShare), 20f)
            add(Ui.sub(c, "Cable already in? Check that FoldDisplay is running in the Mac menu bar, and unplug and plug the cable once. If it stays empty, quit and open FoldDisplay on the Mac."), 14f)
            add(Ui.sub(c, "No USB debugging prompt? Settings, About phone, tap Build number 7 times, then Developer options, USB debugging."), 10f)
            add(Ui.button(c, "Close", "quiet", onClose), 10f)
        } else if (phase == 0) {
            add(RadarView(c))
            add(Ui.kicker(c, "Looking"), 4f)
            add(Ui.title(c, "Looking for your Mac"), 8f)
            macList(::add)
            add(LinearLayout(c).apply { orientation = LinearLayout.VERTICAL; addView(step(1, "Plug the cable into the Mac")); addView(step(2, "Start FoldDisplay in the Mac menu bar")) }, 18f)
            add(Ui.sub(c, "This screen finds it by itself."), 14f)
            add(Ui.button(c, "Close", "quiet", onClose), 18f)
        } else if (connecting) {
            add(LinkView(c, true))
            add(RingView(c), 14f)
            add(Ui.title(c, "Starting the display…"), 10f)
            add(Ui.sub(c, "Your Mac is creating a screen for this phone."), 8f)
        } else {
            add(LinkView(c, true))
            add(LinearLayout(c).apply {
                orientation = LinearLayout.HORIZONTAL
                addView(Ui.chip(c, "USB-C", true))
                addView(Ui.chip(c, "Ready", true), LinearLayout.LayoutParams(-2, -2).apply { leftMargin = Ui.dpi(c, 8f) })
            }, 16f)
            add(Ui.title(c, if (mac.isEmpty()) "Found your Mac" else "Found $mac"), 14f)
            add(Ui.sub(c, "Use this screen as a second display."), 6f)
            if (error.isNotEmpty()) add(Ui.text(c, error, 13f, Ui.BAD).apply { setPadding(Ui.dpi(c, 24f), 0, Ui.dpi(c, 24f), 0) }, 12f)
            add(Ui.button(c, "Connect display", "primary", onConnect), 26f)
            add(Ui.button(c, "Close", "quiet", onClose), 6f)
        }
    }
}

/** Slides in from the top handle while streaming: who, how fast, and Disconnect. */
class ControlSheet(c: Context, private val onDisconnect: () -> Unit, private val onClose: () -> Unit) : LinearLayout(c) {
    private val title = Ui.text(c, "", 15f, Ui.TX, "sans-serif-medium", center = false).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.MIDDLE }
    private val info = Ui.text(c, "", 12f, Ui.MU, center = false)
    private val decode = tile("Decode")
    private val fps = tile("FPS")
    private val dropped = tile("Dropped")

    private class Tile(val box: LinearLayout, val value: TextView)
    private fun tile(label: String): Tile {
        val v = Ui.text(context, "–", 18f, Ui.TX, "sans-serif-medium")
        val l = Ui.text(context, label.uppercase(), 9f, Ui.MU).apply { letterSpacing = 0.08f }
        val b = LinearLayout(context).apply {
            orientation = VERTICAL; gravity = Gravity.CENTER; background = Ui.rounded(context, Ui.S1, 10f, Ui.LINE)
            setPadding(0, Ui.dpi(context, 8f), 0, Ui.dpi(context, 8f)); addView(v); addView(l)
        }
        return Tile(b, v)
    }

    init {
        orientation = VERTICAL
        background = Ui.rounded(c, 0xEE0B0F14.toInt(), 18f, Ui.LINE)
        setPadding(Ui.dpi(c, 16f), Ui.dpi(c, 14f), Ui.dpi(c, 16f), Ui.dpi(c, 14f))
        val head = LinearLayout(c).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val names = LinearLayout(c).apply { orientation = VERTICAL; addView(title); addView(info) }
        head.addView(names, LayoutParams(0, -2, 1f)); head.addView(Ui.chip(c, "Live", true))
        addView(head)
        val stats = LinearLayout(c).apply { orientation = HORIZONTAL }
        for (t in listOf(decode, fps, dropped)) stats.addView(t.box, LayoutParams(0, -2, 1f).apply { rightMargin = Ui.dpi(c, 6f) })
        addView(stats, LayoutParams(-1, -2).apply { topMargin = Ui.dpi(c, 12f); bottomMargin = Ui.dpi(c, 12f) })
        val acts = LinearLayout(c).apply { orientation = HORIZONTAL }
        acts.addView(Ui.button(c, "Disconnect", "danger", onDisconnect), LayoutParams(0, -2, 1f).apply { rightMargin = Ui.dpi(c, 8f) })
        acts.addView(Ui.button(c, "Close app", "card", onClose), LayoutParams(0, -2, 1f))
        addView(acts)
    }

    fun update(mac: String, streamInfo: String, decodeMs: Double, fpsNow: Double, droppedTotal: Int) {
        title.text = if (mac.isEmpty()) "Mac" else mac
        info.text = "USB-C · $streamInfo"
        decode.value.text = String.format("%.0f ms", decodeMs)
        fps.value.text = String.format("%.0f", fpsNow)
        dropped.value.text = "$droppedTotal"
    }
}

/** One-time card: how touch maps to the Mac. */
class CoachCard(c: Context, private val onDone: () -> Unit) : LinearLayout(c) {
    init {
        orientation = VERTICAL
        background = Ui.rounded(c, 0xEE0B0F14.toInt(), 18f, Ui.LINE)
        setPadding(Ui.dpi(c, 18f), Ui.dpi(c, 16f), Ui.dpi(c, 18f), Ui.dpi(c, 14f))
        addView(Ui.kicker(c, "First time").apply { gravity = Gravity.START })
        addView(Ui.text(c, "Touch works like a trackpad", 17f, Ui.TX, "sans-serif-medium", center = false), LayoutParams(-2, -2).apply { topMargin = Ui.dpi(c, 4f) })
        val rows = listOf("Tap" to "click", "Hold" to "right-click", "Two fingers" to "scroll", "Pinch" to "zoom")
        val grid = LinearLayout(c).apply { orientation = VERTICAL }
        for (pair in rows.chunked(2)) {
            val r = LinearLayout(c).apply { orientation = HORIZONTAL }
            for ((a, b) in pair) r.addView(Ui.text(c, "$a  ·  $b", 13f, Ui.MU, center = false), LayoutParams(0, -2, 1f).apply { topMargin = Ui.dpi(c, 8f) })
            grid.addView(r)
        }
        addView(grid)
        addView(Ui.button(c, "Got it", "card", onDone), LayoutParams(-1, -2).apply { topMargin = Ui.dpi(c, 14f) })
    }
}
