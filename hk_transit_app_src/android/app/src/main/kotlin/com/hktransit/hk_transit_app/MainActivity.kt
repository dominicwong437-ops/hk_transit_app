package com.hktransit.hk_transit_app

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.hktransit.hk_transit_app/location"
    private val locationPermissionCode = 9001
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCurrentLocation" -> {
                        if (pendingResult != null) {
                            result.error("BUSY", "正在定位中，請稍候", null)
                            return@setMethodCallHandler
                        }
                        pendingResult = result
                        requestLocationWithPermission()
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.error("INVALID_URL", "無效網址", null)
                        } else {
                            try {
                                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                                startActivity(intent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("OPEN_FAILED", e.message, null)
                            }
                        }
                    }
                    "getPref" -> {
                        val key = call.argument<String>("key")
                        if (key.isNullOrBlank()) {
                            result.success(null)
                        } else {
                            val prefs = getSharedPreferences("hk_transit_prefs", Context.MODE_PRIVATE)
                            result.success(prefs.getString(key, null))
                        }
                    }
                    "setPref" -> {
                        val key = call.argument<String>("key")
                        val value = call.argument<String>("value")
                        if (key.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            val prefs = getSharedPreferences("hk_transit_prefs", Context.MODE_PRIVATE)
                            prefs.edit().putString(key, value).apply()
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun requestLocationWithPermission() {
        val fine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED

        if (fine || coarse) {
            fetchCurrentLocation()
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ),
                locationPermissionCode
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == locationPermissionCode) {
            val granted = grantResults.any { it == PackageManager.PERMISSION_GRANTED }
            if (granted) {
                fetchCurrentLocation()
            } else {
                finishError("PERMISSION_DENIED", "請在手機設定允許定位權限以自動偵測起點")
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun fetchCurrentLocation() {
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val gpsEnabled = try {
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
        } catch (_: Exception) {
            false
        }
        val netEnabled = try {
            lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        } catch (_: Exception) {
            false
        }

        if (!gpsEnabled && !netEnabled) {
            finishError("GPS_DISABLED", "手機定位服務未開啟，請先開啟 GPS 定位")
            return
        }

        // Check for a fresh last known location (< 90 seconds old and accurate within 150m)
        val bestLast = getBestLastKnownLocation(lm)
        if (bestLast != null) {
            val ageMs = System.currentTimeMillis() - bestLast.time
            if (ageMs in 0..90_000 && bestLast.accuracy <= 150f) {
                finishLocation(bestLast)
                return
            }
        }

        val provider = when {
            netEnabled && !gpsEnabled -> LocationManager.NETWORK_PROVIDER
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                lm.allProviders.contains(LocationManager.FUSED_PROVIDER) -> LocationManager.FUSED_PROVIDER
            gpsEnabled -> LocationManager.GPS_PROVIDER
            else -> LocationManager.NETWORK_PROVIDER
        }

        val handler = Handler(Looper.getMainLooper())
        var completed = false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val cancelSignal = CancellationSignal()
            handler.postDelayed({
                if (!completed) {
                    completed = true
                    cancelSignal.cancel()
                    val fallback = getBestLastKnownLocation(lm)
                    if (fallback != null) {
                        finishLocation(fallback)
                    } else {
                        finishError("TIMEOUT", "GPS 定位逾時（室內訊號較弱），請到室外重試或手動搜尋車站")
                    }
                }
            }, 9000)

            try {
                lm.getCurrentLocation(provider, cancelSignal, mainExecutor) { loc ->
                    if (!completed) {
                        completed = true
                        handler.removeCallbacksAndMessages(null)
                        if (loc != null) {
                            finishLocation(loc)
                        } else {
                            val fallback = getBestLastKnownLocation(lm)
                            if (fallback != null) {
                                finishLocation(fallback)
                            } else {
                                finishError("NO_FIX", "暫時未能取得位置，請稍後重試")
                            }
                        }
                    }
                }
            } catch (e: Exception) {
                if (!completed) {
                    completed = true
                    handler.removeCallbacksAndMessages(null)
                    val fallback = getBestLastKnownLocation(lm)
                    if (fallback != null) finishLocation(fallback)
                    else finishError("ERROR", "定位發生錯誤：${e.message}")
                }
            }
        } else {
            val listener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    if (!completed) {
                        completed = true
                        handler.removeCallbacksAndMessages(null)
                        lm.removeUpdates(this)
                        finishLocation(location)
                    }
                }
                override fun onProviderDisabled(p: String) {}
                override fun onProviderEnabled(p: String) {}
                @Deprecated("Deprecated in Android API")
                override fun onStatusChanged(p: String?, status: Int, extras: Bundle?) {}
            }

            handler.postDelayed({
                if (!completed) {
                    completed = true
                    lm.removeUpdates(listener)
                    val fallback = getBestLastKnownLocation(lm)
                    if (fallback != null) {
                        finishLocation(fallback)
                    } else {
                        finishError("TIMEOUT", "GPS 定位逾時，請稍後重試")
                    }
                }
            }, 9000)

            try {
                if (gpsEnabled) {
                    lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 0L, 0f, listener, Looper.getMainLooper())
                }
                if (netEnabled) {
                    lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 0L, 0f, listener, Looper.getMainLooper())
                }
            } catch (e: Exception) {
                if (!completed) {
                    completed = true
                    handler.removeCallbacksAndMessages(null)
                    finishError("ERROR", "定位發生錯誤：${e.message}")
                }
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun getBestLastKnownLocation(lm: LocationManager): Location? {
        val providers = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
            LocationManager.PASSIVE_PROVIDER
        )
        var best: Location? = null
        for (p in providers) {
            val loc = try {
                lm.getLastKnownLocation(p)
            } catch (_: Exception) {
                null
            } ?: continue
            if (best == null || loc.time > best.time) {
                best = loc
            }
        }
        return best
    }

    private fun finishLocation(loc: Location) {
        val res = pendingResult
        pendingResult = null
        res?.success(
            mapOf(
                "lat" to loc.latitude,
                "lng" to loc.longitude,
                "accuracy" to loc.accuracy.toDouble()
            )
        )
    }

    private fun finishError(code: String, message: String) {
        val res = pendingResult
        pendingResult = null
        res?.error(code, message, null)
    }
}
