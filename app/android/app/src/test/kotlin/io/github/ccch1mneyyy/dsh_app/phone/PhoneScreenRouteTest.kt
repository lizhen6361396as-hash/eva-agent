package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class PhoneScreenRouteTest {
    private val route = PhoneScreenRoute()
    private val tasks = PhoneTasks()
    private val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
    private val app = mapOf("app" to "Sample")
    private val open = mapOf("steps" to listOf(app + ("do" to "open")))

    @Test fun enabledAppLaunchDefaultsAndExplicitOverrides() {
        assertTrue(route.defaults("open", Args(app), owner) { true }.bool("background") == true)
        assertFalse(route.defaults("open", Args(app), owner) { false }.provided("background"))
        assertEquals("background", route.defaults("run", Args(open), owner) { true }.str("screen"))
        assertFalse(route.defaults("screen", Args(emptyMap()), owner) { true }.provided("background"))
        for ((name, args) in listOf("open" to mapOf("url" to "https://example.org/"),
            "open" to app + ("background" to false), "run" to open + ("screen" to "main"),
            "run" to mapOf("skill" to "test"), "intent" to mapOf("kind" to "timer"))) {
            assertEquals(args, route.defaults(name, Args(args), owner) { error("explicit route") }.map)
        }
    }

    @Test fun followsRequestWithoutRequiringAFrameAndIsolatesTasks() {
        route.select(owner, PhoneScreen.BACKGROUND)
        val image = Args(mapOf("image" to true))
        assertEquals(mapOf("image" to true, "background" to true), route.defaults("screen", image, owner) { false }.map)
        for (action in listOf("read", "tap", "type", "scroll", "key")) {
            val plan = Args(mapOf("steps" to listOf(mapOf("do" to action))))
            assertEquals("background", route.defaults("run", plan, owner) { false }.str("screen"))
        }
        assertTrue(tasks.finish(owner.taskId))
        assertTrue(route.backgroundOnly(owner.taskId))
        val next = (tasks.begin() as PhoneTasks.Begin.Go).owner
        assertFalse(route.background(next))
        assertFalse(route.backgroundOnly(next.taskId))
        assertSame(image, route.defaults("screen", image, next) { true })
    }

    @Test fun realMainUseKeepsReturnPreference() {
        route.select(owner, PhoneScreen.BACKGROUND)
        assertTrue(route.backgroundOnly(owner.taskId))
        route.select(owner, PhoneScreen.MAIN)
        route.select(owner, PhoneScreen.BACKGROUND)
        assertFalse(route.backgroundOnly(owner.taskId))
    }
}
