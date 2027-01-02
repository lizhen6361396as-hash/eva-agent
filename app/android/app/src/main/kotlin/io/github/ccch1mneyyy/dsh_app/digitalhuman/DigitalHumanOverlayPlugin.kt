package io.github.ccch1mneyyy.dsh_app.digitalhuman

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.MainActivity

/**
 * MethodChannel `eva/digital_human_overlay` (Dart: `lib/digital_human/digital_human_overlay.dart`).
 *
 * Dart → native:
 * - `status` → {native, enabled, showing, permission, canDraw, sdk, manufacturer, error};
 * - `requestPermission` → bool: opens 「显示在其他应用上层」;
 * - `show {spec}` → the status after showing or updating the window;
 * - `hide` → the status after removing it.
 *
 * Native → Dart:
 * - `status {…}` when the window, permission or screen visibility changes;
 * - `onAction {action}` for a card control (small / mode / settings) or long press (menu);
 * - `onTap {expression}` after a tap cycles the expression.
 */
class DigitalHumanOverlayPlugin : FlutterPlugin, ActivityAware {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private var activity: Activity? = null
    private var attached: FlutterPlugin.FlutterPluginBinding? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        attached = binding
        val currentChannel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel = currentChannel
        DigitalHumanOverlay.init(context)
        DigitalHumanOverlay.setListener(object : DigitalHumanOverlay.Listener {
            override fun onStatus(status: Map<String, Any?>) {
                currentChannel.invokeMethod("status", status)
            }

            override fun onAction(action: String) {
                if (action == "settings") bringAppToFront()
                currentChannel.invokeMethod("onAction", mapOf("action" to action))
            }

            override fun onTap(expression: String) {
                currentChannel.invokeMethod("onTap", mapOf("expression" to expression))
            }
        })
        currentChannel.setMethodCallHandler { call, result ->
            if (attached !== binding) {
                result.error("overlay_detached", "Digital human overlay engine detached", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "status" -> result.success(DigitalHumanOverlay.statusMap())
                "requestPermission" -> result.success(DigitalHumanOverlay.requestPermission(activity ?: context))
                "show" -> {
                    val raw = call.arguments as? Map<*, *>
                    if (raw == null) {
                        result.error("bad_args", "Expected a spec map", null)
                    } else {
                        result.success(DigitalHumanOverlay.show(DigitalHumanSpec.fromMap(raw)))
                    }
                }
                "hide" -> result.success(DigitalHumanOverlay.hide())
                else -> result.notImplemented()
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (attached !== binding) return
        attached = null
        channel.setMethodCallHandler(null)
        DigitalHumanOverlay.setListener(null)
        activity = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    private fun bringAppToFront() {
        try {
            val intent = Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            context.startActivity(intent)
        } catch (e: Exception) {
            Log.w("DshDigitalHuman", "could not bring the app forward", e)
        }
    }

    companion object {
        private const val CHANNEL = "eva/digital_human_overlay"
    }
}
