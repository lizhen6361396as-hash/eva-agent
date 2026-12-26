package io.github.ccch1mneyyy.dsh_app.phone

/** Per Core, not per process. A requested display is never evidence of a returned frame. */
internal class PhoneScreenRoute {
    private data class Route(val owner: PhoneTasks.Owner, val screen: PhoneScreen, val usedMain: Boolean)
    @Volatile private var route: Route? = null

    private fun current(owner: PhoneTasks.Owner?) = route?.takeIf {
        owner != null && it.owner.taskId == owner.taskId && it.owner.lifecycle == owner.lifecycle
    }

    // Called under runIfCurrent. Retain the request even if preparing the display fails.
    fun select(owner: PhoneTasks.Owner, screen: PhoneScreen) {
        route = Route(owner, screen, screen == PhoneScreen.MAIN || current(owner)?.usedMain == true)
    }

    fun selected(owner: PhoneTasks.Owner?) = current(owner)?.screen
    fun background(owner: PhoneTasks.Owner?) = selected(owner) == PhoneScreen.BACKGROUND

    // Finishing advances lifecycle, but keeps the same unique task id for delayed return.
    fun backgroundOnly(taskId: Long) = route?.let { it.owner.taskId == taskId && !it.usedMain } == true

    fun defaults(name: String, args: Args, owner: PhoneTasks.Owner?, preferBackground: () -> Boolean): Args {
        val follow = background(owner)
        return when (name) {
            PhoneToolCatalog.OPEN -> if (!args.provided("background") &&
                (follow || args.has("app") && !args.has("url") && preferBackground()))
                Args(args.map + ("background" to true)) else args
            PhoneToolCatalog.SCREEN -> if (follow && !args.provided("background"))
                Args(args.map + ("background" to true)) else args
            PhoneToolCatalog.RUN -> {
                if (args.provided("screen") || args.provided("skill")) return args
                val steps = args.map["steps"] as? List<*> ?: return args
                val opensApp = steps.any { it is Map<*, *> && it["do"] == "open" && it["app"] is String }
                if (follow || opensApp && preferBackground()) Args(args.map + ("screen" to "background")) else args
            }
            else -> args
        }
    }
}
