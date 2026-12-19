package com.one.huaji

import org.json.JSONObject

// 只允许输出协议约定的固定阶段。原生错误、警告和未知字段均可能含账户或会话信息。
private val safeStages = setOf(
    "idle", "starting", "sac", "session", "tls", "nc_auth", "awaiting_tun", "connected",
    "heartbeat_error", "tunnel_stopped", "sac_error", "session_error", "tls_error",
    "nc_error", "adapter_error", "native_error",
)

internal fun vpnStatusLogLine(debuggable: Boolean, raw: String): String? {
    if (!debuggable) return null
    val status = runCatching { JSONObject(raw) }.getOrNull() ?: return "stage=unknown"
    val stage = (status.opt("stage") as? String)?.takeIf { it in safeStages } ?: "unknown"
    val connected = status.opt("connected") == true
    return "stage=$stage connected=$connected"
}
