package com.one.huaji

import android.app.Activity
import com.tencent.mm.opensdk.modelbiz.JumpToBizProfile
import com.tencent.mm.opensdk.openapi.WXAPIFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal object CampusRepair {
    private const val ACCOUNT = "gh_7831212d0ee6"

    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.one.huaji/campus_repair").setMethodCallHandler { call, result ->
            val launched = try {
                when (call.method) {
                    "openAccount" -> openAccount(activity)
                    "openWeChat" -> openWeChat(activity)
                    else -> return@setMethodCallHandler result.notImplemented()
                }
            } catch (_: RuntimeException) {
                false
            }
            result.success(launched)
        }
    }

    private fun openAccount(activity: Activity): Boolean {
        val appId = BuildConfig.WECHAT_APP_ID
        if (appId.isEmpty()) return false
        val api = WXAPIFactory.createWXAPI(activity.applicationContext, appId, true)
        return try {
            api.isWXAppInstalled && api.registerApp(appId) &&
                api.sendReq(JumpToBizProfile.Req().apply { username = ACCOUNT })
        } finally {
            api.detach()
        }
    }

    private fun openWeChat(activity: Activity): Boolean {
        val intent = activity.packageManager.getLaunchIntentForPackage("com.tencent.mm") ?: return false
        activity.startActivity(intent)
        return true
    }
}
