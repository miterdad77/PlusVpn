package com.plusvpn.client

import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.util.Base64
import java.io.ByteArrayOutputStream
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
                            val includeSystem = call.argument<Boolean>("includeSystem") ?: false
                            val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                            val apps = if (Build.VERSION.SDK_INT >= 33) {
                                packageManager.queryIntentActivities(launcher, PackageManager.ResolveInfoFlags.of(0))
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.queryIntentActivities(launcher, 0)
                            }
                            result.success(apps.mapNotNull { info ->
                                val activity = info.activityInfo ?: return@mapNotNull null
                                val packageName = activity.packageName
                                val appInfo = activity.applicationInfo
                                val isSystem = (appInfo.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0 ||
                                    (appInfo.flags and android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
                                if (isSystem && !includeSystem) return@mapNotNull null
                                val icon = try {
                                    val drawable = packageManager.getApplicationIcon(packageName)
                                    val bitmap = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
                                    val canvas = Canvas(bitmap)
                                    drawable.setBounds(0, 0, canvas.width, canvas.height)
                                    drawable.draw(canvas)
                                    val stream = ByteArrayOutputStream()
                                    bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
                                    Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
                                } catch (_: Exception) { "" }
                                mapOf("packageName" to packageName, "label" to info.loadLabel(packageManager).toString(),
                                    "isSystem" to isSystem, "icon" to icon)
                            }.distinctBy { it["packageName"] }.sortedBy { it["label"]?.toString()?.lowercase() })
                        } catch (error: Exception) {
                            result.error("APP_LIST_FAILED", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
