package com.tamilradio.isai.fmradio

import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceFragmentActivity() {
    private val channelName = "com.tamilradio.isai.fmradio/device_info"

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT)
        )
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            if (call.method == "getDeviceInfo") {
                val manufacturer = Build.MANUFACTURER ?: ""
                val brand = Build.BRAND ?: ""
                val model = Build.MODEL ?: ""
                val marketName = try {
                    Settings.Global.getString(contentResolver, "device_name") ?: ""
                } catch (_: Exception) {
                    ""
                }

                val prefix = if (brand.isNotBlank() && !brand.equals(manufacturer, ignoreCase = true) && brand.length > 2) {
                    brand
                } else {
                    manufacturer
                }
                val capPrefix = prefix.replaceFirstChar { if (it.isLowerCase()) it.titlecase() else it.toString() }
                val combinedModel = if (model.lowercase().startsWith(capPrefix.lowercase()) || capPrefix.isBlank()) {
                    model
                } else {
                    "$capPrefix $model"
                }

                val displayModel = if (marketName.isNotBlank() && !marketName.equals(model, ignoreCase = true)) {
                    "$marketName ($combinedModel)"
                } else {
                    combinedModel
                }

                result.success(
                    mapOf(
                        "manufacturer" to manufacturer,
                        "brand" to brand,
                        "model" to model,
                        "deviceModel" to displayModel.trim(),
                        "osVersion" to "Android ${Build.VERSION.RELEASE ?: ""}"
                    )
                )
            } else {
                result.notImplemented()
            }
        }
    }
}
