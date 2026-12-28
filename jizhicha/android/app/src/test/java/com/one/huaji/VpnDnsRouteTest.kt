package com.one.huaji

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class VpnDnsRouteTest {
    @Test
    fun gatewayDnsServersEachNeedOneHostRoute() {
        val status = JSONObject(
            """{"dns_servers":["198.51.100.10","198.51.100.11","198.51.100.12"," 198.51.100.10 "]}""",
        )
        val servers = mutableListOf<Pair<String, Boolean>>()
        forEachVpnDnsServer(status, emptySet()) { server, needsRoute -> servers.add(server to needsRoute) }
        assertEquals(
            listOf("198.51.100.10" to true, "198.51.100.11" to true, "198.51.100.12" to true),
            servers,
        )
    }

    @Test
    fun existingHostRouteSkipsOnlyTheRouteAndInvalidServersAreIgnored() {
        val status = JSONObject(
            """{"dns_servers":[null," ","jw.huse.cn","::1","198.51.100","198.51.100.256","198.51.100.01",
                "0.0.0.0","127.0.0.1","224.0.0.1"," 198.51.100.10 ","198.51.100.11"]}""",
        )
        val servers = mutableListOf<Pair<String, Boolean>>()
        forEachVpnDnsServer(status, setOf("198.51.100.10")) { server, needsRoute ->
            servers.add(server to needsRoute)
        }
        assertEquals(listOf("198.51.100.10" to false, "198.51.100.11" to true), servers)
    }
}
