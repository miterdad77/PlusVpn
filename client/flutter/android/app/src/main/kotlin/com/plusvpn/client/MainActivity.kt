package com.plusvpn.client

import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "plusvpn/app_routing")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getLaunchableApps" -> {
                        try {
                            val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                            val apps = if (Build.VERSION.SDK_INT >= 33) {
                                packageManager.queryIntentActivities(launcher, PackageManager.ResolveInfoFlags.of(0))
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.queryIntentActivities(launcher, 0)
                            }
                            result.success(apps.mapNotNull { info ->
                                val packageName = info.activityInfo?.packageName ?: return@mapNotNull null
                                mapOf("packageName" to packageName, "label" to info.loadLabel(packageManager).toString())
                            }.distinctBy { it["packageName"] }.sortedBy { it["label"]?.lowercase() })
                        } catch (error: Exception) {
                            result.error("APP_LIST_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
