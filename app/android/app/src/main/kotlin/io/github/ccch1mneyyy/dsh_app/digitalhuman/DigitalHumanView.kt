package io.github.ccch1mneyyy.dsh_app.digitalhuman

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.SweepGradient
import android.graphics.Matrix
import android.util.TypedValue
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import android.view.animation.LinearInterpolator
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * The digital human window content: idle portrait in front of a slowly turning blue/purple
 * neon halo, with a tap switching expression and a drag that moves the window. The big card
 * adds three round controls at the bottom ([CONTROL_*]); everything they mean is decided by
 * Dart, this view only reports which one was tapped.
 *
 * Drawing only — window flags, keep-alive, keyguard and battery are [DigitalHumanOverlay]'s.
 */
internal class DigitalHumanView(context: Context) : View(context) {
    interface Listener {
        fun onDrag(dx: Float, dy: Float)
        fun onDragEnd()
        fun onTap(expression: String)
        fun onLongPress()
        fun onAction(action: String)
    }

    var listener: Listener? = null

    private var spec: DigitalHumanSpec = DigitalHumanSpec.fromMap(emptyMap<String, Any?>())
    private var idle: Bitmap? = null
    private var expressionImages: Map<String, Bitmap> = emptyMap()
    private var imagesKey: String? = null

    private val density = resources.displayMetrics.density
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop

    private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val imagePaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val placeholderPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val controlFill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val controlStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val controlText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = sp(11f)
        textAlign = Paint.Align.LEFT
        isFakeBoldText = true
    }

    private var rotation = 0f
    private var phase = 0f
    private var animator: ValueAnimator? = null
    private var animationsEnabled = true
    private var tilt = 0f
    private var tiltAnimator: ValueAnimator? = null
    private var tiltSide = 1f

    private var downRawX = 0f
    private var downRawY = 0f
    private var lastRawX = 0f
    private var lastRawY = 0f
    private var dragging = false
    private var longPressed = false
    private val longPressRunnable = Runnable {
        if (!dragging) {
            longPressed = true
            listener?.onLongPress()
        }
    }

    /** Drawn control rectangles from the last big-card frame, in view coordinates. */
    private var controlRects: List<Pair<String, RectF>> = emptyList()

    private fun dp(value: Float) = value * density
    private fun sp(value: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, value, resources.displayMetrics)

    init {
        setLayerType(LAYER_TYPE_HARDWARE, null)
        contentDescription = "EVA 数字人"
    }

    fun setSpec(next: DigitalHumanSpec) {
        val previous = spec
        spec = next
        contentDescription = "${next.name} 数字人"
        if (previous.imagePath != next.imagePath ||
            previous.expressions != next.expressions ||
            previous.version != next.version
        ) {
            loadImages()
        }
        invalidate()
    }

    fun setAnimationsEnabled(enabled: Boolean) {
        if (animationsEnabled == enabled) return
        animationsEnabled = enabled
        if (enabled) startAnimator() else stopAnimator()
        invalidate()
    }

    private fun loadImages() {
        val key = buildString {
            append(spec.version).append('|')
            append(spec.imagePath ?: "")
            spec.expressions.forEach { (name, path) -> append('|').append(name).append(':').append(path) }
        }
        if (imagesKey == key) return
        imagesKey = key
        idle = decode(spec.imagePath)
        val loaded = LinkedHashMap<String, Bitmap>()
        spec.expressions.forEach { (name, path) -> decode(path)?.let { loaded[name] = it } }
        expressionImages = loaded
    }

    private fun decode(path: String?): Bitmap? {
        if (path.isNullOrBlank()) return null
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / sample > 1024 || bounds.outHeight / sample > 1024) sample *= 2
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
        } catch (_: Throwable) {
            null
        }
    }

    private fun startAnimator() {
        if (animator?.isRunning == true || !isAttachedToWindow) return
        animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 6000L
            repeatCount = ValueAnimator.INFINITE
            interpolator = LinearInterpolator()
            addUpdateListener { value ->
                phase = value.animatedValue as Float
                rotation = phase * 360f
                invalidate()
            }
            start()
        }
    }

    private fun stopAnimator() {
        animator?.cancel()
        animator = null
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (animationsEnabled) startAnimator()
    }

    override fun onDetachedFromWindow() {
        stopAnimator()
        tiltAnimator?.cancel()
        tiltAnimator = null
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val widthF = width.toFloat()
        val heightF = height.toFloat()
        if (widthF <= 0f || heightF <= 0f) return
        val controlHeight = if (spec.big) dp(CONTROL_BAR_HEIGHT) else 0f
        val stageBottom = heightF - controlHeight
        val cx = widthF / 2f
        val ringCy = stageBottom * if (spec.big) 0.44f else 0.46f
        val ringRadius = min(widthF * 0.44f, stageBottom * 0.40f)
        drawHalo(canvas, cx, ringCy, ringRadius)
        drawCharacter(canvas, cx, stageBottom, widthF)
        if (spec.big) drawControls(canvas, widthF, heightF)
    }

    private fun drawHalo(canvas: Canvas, cx: Float, cy: Float, radius: Float) {
        val breath = 0.5f + 0.5f * sin(phase * 2.0 * Math.PI).toFloat()
        val r = radius * (1f + 0.035f * breath)
        val shader = SweepGradient(cx, cy, spec.haloA, spec.haloB).apply {
            val matrix = Matrix()
            matrix.setRotate(rotation, cx, cy)
            setLocalMatrix(matrix)
        }
        // Glow as stacked translucent strokes instead of a blur mask filter: this runs on a
        // hardware layer every frame, and BlurMaskFilter is not dependable there.
        ringPaint.shader = shader
        ringPaint.maskFilter = null
        ringPaint.strokeWidth = dp(12f)
        ringPaint.alpha = 22 + (12 * breath).toInt()
        canvas.drawCircle(cx, cy, r, ringPaint)
        ringPaint.strokeWidth = dp(7f)
        ringPaint.alpha = 48 + (18 * breath).toInt()
        canvas.drawCircle(cx, cy, r, ringPaint)
        ringPaint.strokeWidth = dp(2.4f)
        ringPaint.alpha = 235
        canvas.drawCircle(cx, cy, r, ringPaint)

        val inner = SweepGradient(cx, cy, spec.haloB, spec.haloA).apply {
            val matrix = Matrix()
            matrix.setRotate(-rotation * 1.6f, cx, cy)
            setLocalMatrix(matrix)
        }
        ringPaint.shader = inner
        ringPaint.strokeWidth = dp(1.1f)
        ringPaint.alpha = 180
        canvas.drawCircle(cx, cy, r * 0.84f, ringPaint)
        ringPaint.shader = null

        val angle = Math.toRadians(rotation.toDouble())
        for (i in 0..1) {
            val a = angle + i * Math.PI
            dotPaint.color = if (i == 0) spec.haloA else spec.haloB
            dotPaint.alpha = 235
            canvas.drawCircle(
                cx + cos(a).toFloat() * r,
                cy + sin(a).toFloat() * r,
                dp(2.8f),
                dotPaint,
            )
        }
    }

    private fun drawCharacter(canvas: Canvas, cx: Float, bottom: Float, maxWidth: Float) {
        val bitmap = expressionImages[spec.expression] ?: idle
        val bob = if (animationsEnabled) sin(phase * 2.0 * Math.PI).toFloat() * dp(1.1f) else 0f
        canvas.save()
        canvas.translate(0f, bob)
        if (bitmap != null) {
            val scale = min(maxWidth / bitmap.width, bottom / bitmap.height)
            val drawW = bitmap.width * scale
            val drawH = bitmap.height * scale
            val left = cx - drawW / 2f
            val top = bottom - drawH
            canvas.save()
            canvas.rotate(tilt, cx, bottom - drawH * 0.35f)
            canvas.drawBitmap(bitmap, null, RectF(left, top, left + drawW, top + drawH), imagePaint)
            canvas.restore()
        } else {
            drawPlaceholder(canvas, cx, bottom)
        }
        canvas.restore()
    }

    private fun drawPlaceholder(canvas: Canvas, cx: Float, bottom: Float) {
        val r = min(width.toFloat(), bottom) * 0.22f
        placeholderPaint.color = spec.haloA
        placeholderPaint.alpha = 120
        canvas.drawCircle(cx, bottom - r * 3.1f, r, placeholderPaint)
        canvas.drawRoundRect(
            RectF(cx - r * 1.8f, bottom - r * 2.2f, cx + r * 1.8f, bottom),
            r, r, placeholderPaint,
        )
        placeholderPaint.color = spec.haloB
        placeholderPaint.alpha = 70
        canvas.drawCircle(cx, bottom - r * 3.1f, r * 0.55f, placeholderPaint)
    }

    private fun drawControls(canvas: Canvas, widthF: Float, heightF: Float) {
        val pad = dp(8f)
        val gap = dp(6f)
        val top = heightF - dp(46f)
        val bottom = heightF - dp(6f)
        val labels = listOf(
            ACTION_SMALL to "小窗",
            ACTION_MODE to if (spec.mode == "command") "指挥" else "闲聊",
            ACTION_HIDE to "收起",
            ACTION_SETTINGS to "设置",
        )
        val buttonWidth = (widthF - pad * 2 - gap * 3) / 4f
        controlFill.color = Color.argb(205, 14, 18, 30)
        controlStroke.color = Color.argb(170, Color.red(spec.haloA), Color.green(spec.haloA), Color.blue(spec.haloA))
        controlStroke.strokeWidth = dp(1f)
        controlText.color = Color.WHITE
        controlRects = labels.mapIndexed { index, (action, label) ->
            val left = pad + index * (buttonWidth + gap)
            val rect = RectF(left, top, left + buttonWidth, bottom)
            canvas.drawRoundRect(rect, dp(13f), dp(13f), controlFill)
            canvas.drawRoundRect(rect, dp(13f), dp(13f), controlStroke)
            val textWidth = controlText.measureText(label)
            val metrics = controlText.fontMetrics
            val baseline = rect.centerY() - (metrics.ascent + metrics.descent) / 2f
            canvas.drawText(label, rect.centerX() - textWidth / 2f, baseline, controlText)
            action to rect
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downRawX = event.rawX
                downRawY = event.rawY
                lastRawX = event.rawX
                lastRawY = event.rawY
                dragging = false
                longPressed = false
                removeCallbacks(longPressRunnable)
                postDelayed(longPressRunnable, LONG_PRESS_MS)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.rawX - lastRawX
                val dy = event.rawY - lastRawY
                if (!dragging && hypot(event.rawX - downRawX, event.rawY - downRawY) > touchSlop) {
                    dragging = true
                    removeCallbacks(longPressRunnable)
                }
                if (dragging) {
                    lastRawX = event.rawX
                    lastRawY = event.rawY
                    listener?.onDrag(dx, dy)
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                removeCallbacks(longPressRunnable)
                if (dragging) {
                    listener?.onDragEnd()
                } else if (!longPressed) {
                    handleTap(event.x, event.y)
                }
                dragging = false
                return true
            }
            MotionEvent.ACTION_CANCEL -> {
                removeCallbacks(longPressRunnable)
                dragging = false
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }

    private fun handleTap(x: Float, y: Float) {
        if (spec.big) {
            for ((action, rect) in controlRects) {
                if (rect.contains(x, y)) {
                    listener?.onAction(action)
                    return
                }
            }
        }
        performClick()
        cycleExpression()
    }

    private fun cycleExpression() {
        val choices = listOf("neutral") + expressionImages.keys.filter { it != "neutral" }
        val index = choices.indexOf(spec.expression).coerceAtLeast(0)
        val next = choices[(index + 1) % choices.size]
        spec = spec.withExpression(next)
        listener?.onTap(next)
        tiltSide = -tiltSide
        tiltAnimator?.cancel()
        tilt = 6f * tiltSide
        tiltAnimator = ValueAnimator.ofFloat(tilt, 0f).apply {
            duration = 420L
            interpolator = DecelerateInterpolator()
            addUpdateListener { value ->
                tilt = value.animatedValue as Float
                invalidate()
            }
            start()
        }
        invalidate()
    }

    companion object {
        const val ACTION_SMALL = "small"
        const val ACTION_MODE = "mode"
        const val ACTION_HIDE = "hide"
        const val ACTION_SETTINGS = "settings"

        private const val CONTROL_BAR_HEIGHT = 52f
        private const val LONG_PRESS_MS = 480L

        private fun dp(context: Context, value: Float) =
            (value * context.resources.displayMetrics.density).roundToInt()

        /** Window size for a form factor: a half-body strip, or the larger card with controls. */
        fun sizePx(context: Context, big: Boolean): Pair<Int, Int> =
            if (big) dp(context, 220f) to dp(context, 360f) else dp(context, 120f) to dp(context, 172f)
    }
}
