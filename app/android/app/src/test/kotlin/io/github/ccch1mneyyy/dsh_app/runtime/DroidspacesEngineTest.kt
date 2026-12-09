package io.github.ccch1mneyyy.dsh_app.runtime

import org.junit.Assert.*
import org.junit.Test

class DroidspacesEngineTest {
    @Test fun quotedShellWordsSurviveSpacesAndApostrophes() {
        assertEquals("'a b'\\''c'", DroidspacesEngine.quote("a b'c"))
        assertEquals("'x y'", DroidspacesEngine.quote("x y"))
    }

    @Test fun invalidArgumentsFailClosed() {
        for (bad in listOf("a\nb", "c\rd", "e\u0000f")) {
            assertThrows(IllegalArgumentException::class.java) { DroidspacesEngine.quote(bad) }
        }
    }

    @Test fun runCommandBuildsCliCallWithDashDashSeparator() {
        assertEquals(
            listOf(DroidspacesEngine.CLI, "-n", "dsh", "run", "--", "dsh", "web", "--port", "3081"),
            DroidspacesEngine.runArgs("dsh", listOf("dsh", "web", "--port", "3081")),
        )
    }

    @Test fun startBindsPortRangeOnBothEnds() {
        assertEquals(
            listOf(DroidspacesEngine.CLI, "-n", "dsh", "start", "--port", "3081:3081"),
            DroidspacesEngine.startArgs("dsh", 3081),
        )
    }

    @Test fun suCommandJoinsQuotedWordsUnderSu() {
        assertEquals(
            "su -c " + DroidspacesEngine.quote(DroidspacesEngine.CLI) + " -n dsh run -- dsh web",
            DroidspacesEngine.suCommand(DroidspacesEngine.runArgs("dsh", listOf("dsh", "web"))),
        )
    }

    @Test fun runningStateIsReadFromInfoJson() {
        assertTrue(DroidspacesEngine.parseRunning("""{"name":"dsh","running":true}"""))
        assertTrue(DroidspacesEngine.parseRunning("""{"running": true, "pid": 12}"""))
        assertFalse(DroidspacesEngine.parseRunning("""{"running":false}"""))
        assertFalse(DroidspacesEngine.parseRunning("{}"))
        assertFalse(DroidspacesEngine.parseRunning("not json"))
    }
}
