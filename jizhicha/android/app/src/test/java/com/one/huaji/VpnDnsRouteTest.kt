package com.one.huaji

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class VpnDnsRouteTest {
    @Test
    fun gatewayDnsServersEachNeedOneHostRoute() {
        val status = JSONObject(
            """{"dns_servers":["172.16.0.10","172.16.0.11","172.16.0.12"," 172.16.0.10 "]}""",
        )
        val servers = mutableListOf<Pair<String, Boolean>>()
        forEachVpnDnsServer(status, emptySet()) { server, needsRoute -> servers.add(server to needsRoute) }
        assertEquals(
            listOf("172.16.0.10" to true, "172.16.0.11" to true, "172.16.0.12" to true),
            servers,
        )
    }

    @Test
    fun existingHostRouteSkipsOnlyTheRouteAndInvalidServersAreIgnored() {
        val status = JSONObject(
            """{"dns_servers":[null," ","jw.huse.cn","::1","172.16.0","172.16.0.256","172.16.0.01",
                "0.0.0.0","127.0.0.1","224.0.0.1"," 172.16.0.10 ","172.16.0.11"]}""",
        )
        val servers = mutableListOf<Pair<String, Boolean>>()
        forEachVpnDnsServer(status, setOf("172.16.0.10")) { server, needsRoute ->
            servers.add(server to needsRoute)
        }
        assertEquals(listOf("172.16.0.10" to false, "172.16.0.11" to true), servers)
    }
}
