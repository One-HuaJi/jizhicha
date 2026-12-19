package com.one.huaji

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VpnStatusLogTest {
    private val status = """
        {"stage":"sac_error","connected":false,"username":"demo-user","password":"demo-password",
         "token":"demo-token","virtual_ip":"demo-address","error":"private-error",
         "warning":"private-warning","message":"private-message","routes":["private-route"]}
    """.trimIndent()

    @Test
    fun releaseNeverLogsStatusOrParseFailures() {
        assertNull(vpnStatusLogLine(false, status))
        assertNull(vpnStatusLogLine(false, "private-unparseable-input"))
    }

    @Test
    fun debugOnlyLogsKnownStageAndBoolean() {
        assertEquals("stage=sac_error connected=false", vpnStatusLogLine(true, status))
        assertEquals(
            "stage=connected connected=true",
            vpnStatusLogLine(true, """{"stage":"connected","connected":true}"""),
        )
    }

    @Test
    fun unexpectedTypesAndArbitraryStagesAreNeverEchoed() {
        for (stage in listOf(""""connected\nprivate-value"""", """{"secret":"private-value"}""", "null")) {
            val raw = """{"stage":$stage,"connected":"private-value"}"""
            assertEquals("stage=unknown connected=false", vpnStatusLogLine(true, raw))
        }
        assertEquals("stage=unknown", vpnStatusLogLine(true, "private-unparseable-input"))
    }
}
