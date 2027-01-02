package io.github.ccch1mneyyy.dsh_app.digitalhuman

import android.graphics.Color

/**
 * One snapshot of what the out-of-app digital human overlay should show. Built on the
 * Dart side (`lib/digital_human/digital_human_controller.dart`), replacing the whole
 * spec on every push: the overlay keeps no persona or pack state of its own.
 */
internal data class DigitalHumanSpec(
    val packId: String,
    val name: String,
    val style: String,
    val persona: String,
    val imagePath: String?,
    val expressions: Map<String, String>,
    val formFactor: String,
    val haloA: Int,
    val haloB: Int,
    val clickThrough: Boolean,
    val mode: String,
    val state: String,
    val expression: String,
    val version: Int,
) {
    val big: Boolean get() = formFactor == FORM_BIG

    fun withFormFactor(value: String): DigitalHumanSpec =
        if (value == formFactor) this else copy(formFactor = if (value == FORM_BIG) FORM_BIG else FORM_SMALL)

    fun withExpression(value: String): DigitalHumanSpec =
        if (value == expression) this else copy(expression = value)

    fun withClickThrough(value: Boolean): DigitalHumanSpec =
        if (value == clickThrough) this else copy(clickThrough = value)

    companion object {
        const val FORM_SMALL = "small"
        const val FORM_BIG = "big"

        val defaultHaloA: Int = Color.parseColor("#5B8CFF")
        val defaultHaloB: Int = Color.parseColor("#B44DFF")

        fun fromMap(raw: Map<*, *>): DigitalHumanSpec {
            val expressions = LinkedHashMap<String, String>()
            val rawExpressions = raw["expressions"]
            if (rawExpressions is Map<*, *>) {
                rawExpressions.forEach { (key, value) ->
                    if (key is String && value is String && value.isNotEmpty()) expressions[key] = value
                }
            }
            return DigitalHumanSpec(
                packId = (raw["packId"] as? String)?.takeIf { it.isNotBlank() } ?: "eva-default",
                name = (raw["name"] as? String)?.takeIf { it.isNotBlank() } ?: "EVA 数字人",
                style = (raw["style"] as? String) ?: "realistic",
                persona = (raw["persona"] as? String) ?: "",
                imagePath = (raw["imagePath"] as? String)?.takeIf { it.isNotBlank() },
                expressions = expressions,
                formFactor = if ((raw["formFactor"] as? String) == FORM_BIG) FORM_BIG else FORM_SMALL,
                haloA = parseColor(raw["haloA"] as? String, defaultHaloA),
                haloB = parseColor(raw["haloB"] as? String, defaultHaloB),
                clickThrough = raw["clickThrough"] == true,
                mode = (raw["mode"] as? String) ?: "chat",
                state = (raw["state"] as? String) ?: "idle",
                expression = (raw["expression"] as? String) ?: "neutral",
                version = (raw["version"] as? Number)?.toInt() ?: 0,
            )
        }

        private fun parseColor(value: String?, fallback: Int): Int {
            if (value.isNullOrBlank()) return fallback
            return try {
                Color.parseColor(value)
            } catch (_: IllegalArgumentException) {
                fallback
            }
        }
    }
}
