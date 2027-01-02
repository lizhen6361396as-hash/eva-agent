package io.github.ccch1mneyyy.dsh_app.digitalhuman

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import kotlin.math.roundToInt

/**
 * Owns the single out-of-app digital human window (type APPLICATION_OVERLAY) and its
 * process-wide state. Dart sends a complete [DigitalHumanSpec] on every change; this object
 * keeps the position, the permission answer and the screen/keyguard/battery visibility rules.
 * Main thread only, like the pet overlay it is modelled on.
 */
internal object DigitalHumanOverlay {
    interface Listener {
        fun onStatus(status: Map<String, Any?>)
        fun onAction(action: String)
        fun onTap(expression: String)
    }

    private const val TAG = "DshDigitalHuman"
    private const val PREFS = "eva_digital_human_overlay"
    private const val K_X = "x"
    private const val K_Y = "y"

    private val mainHandler = Handler(Looper.getMainLooper())

    private var appContext: Context? = null
    private var initialized = false
    private var receiver: BroadcastReceiver? = null

    private var windowManager: WindowManager? = null
    private var view: DigitalHumanView? = null
    private var params: WindowManager.LayoutParams? = null
    private var spec: DigitalHumanSpec = DigitalHumanSpec.fromMap(emptyMap<String, Any?>())
    private var enabled = false
    private var windowAttached = false
    private var blocked = false
    private var lastError: String? = null
    private var listener: Listener? = null
    private var lowBattery = false

    /** Sub-pixel remainder between drag events, so slow drags still move. */
    private var pendingDragX = 0f
    private var pendingDragY = 0f

    fun init(context: Context) {
        if (initialized) return
        appContext = context.applicationContext
        registerReceiver()
        initialized = true
    }

    fun setListener(next: Listener?) {
        listener = next
    }

    fun statusMap(): Map<String, Any?> {
        val context = appContext
        val canDraw = context != null && Settings.canDrawOverlays(context)
        val permission = when {
            !canDraw -> "denied"
            blocked -> "blocked"
            else -> "granted"
        }
        return mapOf(
            "native" to true,
            "enabled" to enabled,
            "showing" to (view != null && windowAttached),
            "permission" to permission,
            "canDraw" to canDraw,
            "sdk" to Build.VERSION.SDK_INT,
            "manufacturer" to Build.MANUFACTURER,
            "error" to lastError,
        )
    }

    fun show(next: DigitalHumanSpec): Map<String, Any?> {
        val context = appContext ?: return statusMap()
        spec = next
        blocked = false
        lastError = null
        if (!Settings.canDrawOverlays(context)) {
            enabled = false
            lastError = "permission_denied"
            detachWindow()
            emitStatus()
            return statusMap()
        }
        enabled = true
        if (windowManager != null) {
            applySpec()
        } else if (shouldBeVisible(context)) {
            if (!attachWindow()) {
                enabled = false
                emitStatus()
                return statusMap()
            }
        }
        DigitalHumanOverlayService.ensure(context, true)
        emitStatus()
        return statusMap()
    }

    fun hide(): Map<String, Any?> {
        enabled = false
        pendingDragX = 0f
        pendingDragY = 0f
        detachWindow()
        appContext?.let { DigitalHumanOverlayService.ensure(it, false) }
        emitStatus()
        return statusMap()
    }

    fun requestPermission(context: Context): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}"),
            )
            if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (e: Exception) {
            Log.w(TAG, "overlay permission settings unavailable", e)
            false
        }
    }

    private fun attachWindow(): Boolean {
        val context = appContext ?: return false
        val manager = context.getSystemService(WindowManager::class.java) ?: return false
        val overlay = DigitalHumanView(context)
        overlay.listener = object : DigitalHumanView.Listener {
            override fun onDrag(dx: Float, dy: Float) = dragBy(dx, dy)
            override fun onDragEnd() {
                params?.let { savePosition(it.x, it.y) }
                pendingDragX = 0f
                pendingDragY = 0f
            }
            override fun onTap(expression: String) {
                spec = spec.withExpression(expression)
                listener?.onTap(expression)
            }
            override fun onLongPress() {
                val current = listener
                if (current != null) {
                    current.onAction("menu")
                } else {
                    applyFormFactor(if (spec.big) DigitalHumanSpec.FORM_SMALL else DigitalHumanSpec.FORM_BIG)
                }
            }
            override fun onAction(action: String) = handleAction(action)
        }
        overlay.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(v: View) {
                if (view === v) {
                    windowAttached = true
                    emitStatus()
                }
            }
            override fun onViewDetachedFromWindow(v: View) {
                if (view === v) windowAttached = false
            }
        })
        val (width, height) = DigitalHumanView.sizePx(context, spec.big)
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val metrics = context.resources.displayMetrics
        val lp = WindowManager.LayoutParams(
            width,
            height,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                (if (spec.clickThrough) WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE else 0),
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = prefs.getInt(K_X, 16).coerceIn(0, maxOf(0, metrics.widthPixels - width))
            y = prefs.getInt(K_Y, 220).coerceIn(0, maxOf(0, metrics.heightPixels - height))
        }
        overlay.setSpec(spec)
        overlay.setAnimationsEnabled(shouldAnimate())
        // The attach callback can arrive inside addView, so the window must already be ours
        // when it does.
        windowManager = manager
        view = overlay
        params = lp
        windowAttached = false
        try {
            manager.addView(overlay, lp)
        } catch (e: Exception) {
            Log.w(TAG, "could not add the digital human window", e)
            windowManager = null
            view = null
            params = null
            blocked = true
            lastError = e.javaClass.simpleName
            return false
        }
        return true
    }

    private fun detachWindow() {
        val currentView = view
        val manager = windowManager
        view = null
        params = null
        windowManager = null
        windowAttached = false
        if (currentView != null && manager != null) {
            try {
                manager.removeViewImmediate(currentView)
            } catch (e: Exception) {
                Log.w(TAG, "could not remove the digital human window", e)
            }
        }
    }

    private fun applySpec() {
        val currentView = view ?: return
        val manager = windowManager ?: return
        val lp = params ?: return
        val context = appContext ?: return
        currentView.setSpec(spec)
        currentView.setAnimationsEnabled(shouldAnimate())
        val (width, height) = DigitalHumanView.sizePx(context, spec.big)
        val sizeChanged = lp.width != width || lp.height != height
        val touchesChanged =
            ((lp.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE) != 0) != spec.clickThrough
        if (touchesChanged) {
            lp.flags = if (spec.clickThrough) {
                lp.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
            } else {
                lp.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE.inv()
            }
        }
        if (sizeChanged) {
            lp.width = width
            lp.height = height
            val metrics = context.resources.displayMetrics
            lp.x = lp.x.coerceIn(0, maxOf(0, metrics.widthPixels - width))
            lp.y = lp.y.coerceIn(0, maxOf(0, metrics.heightPixels - height))
        }
        if (sizeChanged || touchesChanged) {
            try {
                manager.updateViewLayout(currentView, lp)
            } catch (e: Exception) {
                Log.w(TAG, "could not update the digital human window", e)
            }
        }
    }

    private fun dragBy(dx: Float, dy: Float) {
        val context = appContext ?: return
        val currentView = view ?: return
        val manager = windowManager ?: return
        val lp = params ?: return
        pendingDragX += dx
        pendingDragY += dy
        val stepX = pendingDragX.roundToInt()
        val stepY = pendingDragY.roundToInt()
        if (stepX == 0 && stepY == 0) return
        pendingDragX -= stepX
        pendingDragY -= stepY
        val metrics = context.resources.displayMetrics
        lp.x = (lp.x + stepX).coerceIn(0, maxOf(0, metrics.widthPixels - lp.width))
        lp.y = (lp.y + stepY).coerceIn(0, maxOf(0, metrics.heightPixels - lp.height))
        try {
            manager.updateViewLayout(currentView, lp)
        } catch (e: Exception) {
            Log.w(TAG, "could not drag the digital human window", e)
        }
    }

    private fun handleAction(action: String) {
        when (action) {
            DigitalHumanView.ACTION_SMALL -> applyFormFactor(DigitalHumanSpec.FORM_SMALL)
            DigitalHumanView.ACTION_SETTINGS,
            DigitalHumanView.ACTION_MODE,
            DigitalHumanView.ACTION_HIDE -> Unit
        }
        listener?.onAction(action)
    }

    private fun applyFormFactor(value: String) {
        spec = spec.withFormFactor(value)
        if (view != null) applySpec()
        params?.let { savePosition(it.x, it.y) }
    }

    private fun shouldBeVisible(context: Context): Boolean {
        val keyguard = context.getSystemService(KeyguardManager::class.java)
        val power = context.getSystemService(PowerManager::class.java)
        return keyguard?.isKeyguardLocked != true && power?.isInteractive != false
    }

    private fun shouldAnimate(): Boolean {
        val context = appContext ?: return false
        val power = context.getSystemService(PowerManager::class.java)
        return !lowBattery && power?.isPowerSaveMode != true
    }

    private fun syncVisibility() {
        val context = appContext ?: return
        if (!enabled) {
            detachWindow()
            return
        }
        if (shouldBeVisible(context)) {
            if (windowManager == null) {
                attachWindow()
            } else {
                view?.setAnimationsEnabled(shouldAnimate())
            }
        } else {
            detachWindow()
        }
        emitStatus()
    }

    private fun registerReceiver() {
        val context = appContext ?: return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_BATTERY_LOW)
            addAction(Intent.ACTION_BATTERY_OKAY)
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
        }
        val next = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                when (intent?.action) {
                    Intent.ACTION_BATTERY_LOW -> lowBattery = true
                    Intent.ACTION_BATTERY_OKAY -> lowBattery = false
                }
                syncVisibility()
            }
        }
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        lowBattery = level >= 0 && scale > 0 && level * 100 / scale <= 15
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(next, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(next, filter)
            }
            receiver = next
        } catch (e: Exception) {
            Log.w(TAG, "could not watch screen state", e)
        }
    }

    private fun savePosition(x: Int, y: Int) {
        val context = appContext ?: return
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putInt(K_X, x)
            .putInt(K_Y, y)
            .apply()
    }

    private fun emitStatus() {
        val current = listener ?: return
        val status = statusMap()
        if (Looper.myLooper() == Looper.getMainLooper()) {
            current.onStatus(status)
        } else {
            mainHandler.post { current.onStatus(status) }
        }
    }
}
