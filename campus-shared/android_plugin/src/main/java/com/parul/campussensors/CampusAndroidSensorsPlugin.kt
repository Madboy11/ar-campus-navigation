package com.parul.campussensors

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Looper
import android.provider.MediaStore
import org.godotengine.godot.Dictionary
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.UsedByGodot
import java.io.File

class CampusAndroidSensorsPlugin(godot: Godot) : GodotPlugin(godot), LocationListener, SensorEventListener {

    private var locationManager: LocationManager? = null
    private var sensorManager: SensorManager? = null
    private var pressureSensor: Sensor? = null

    @Volatile
    private var latestLocation: Location? = null

    @Volatile
    private var updatesActive: Boolean = false

    @Volatile
    private var latestPressureHpa: Float = -1f

    override fun getPluginName(): String = "CampusAndroidSensors"

    private fun ctx(): Context? = activity ?: godot.getActivity()

    private fun hasLocationPermission(context: Context): Boolean {
        val fine = context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    @SuppressLint("MissingPermission")
    @UsedByGodot
    fun startLocationUpdates(intervalMs: Int): Boolean {
        val act: Activity = activity ?: return false
        if (!hasLocationPermission(act)) {
            return false
        }
        val lm = act.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        locationManager = lm

        val sm = act.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        sensorManager = sm
        pressureSensor = sm?.getDefaultSensor(Sensor.TYPE_PRESSURE)

        act.runOnUiThread {
            try {
                // Seed immediately from best last known location
                val providers = mutableListOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    providers.add(LocationManager.FUSED_PROVIDER)
                }
                for (p in providers) {
                    if (runCatching { lm.isProviderEnabled(p) }.getOrDefault(false)) {
                        val last = runCatching { lm.getLastKnownLocation(p) }.getOrNull()
                        if (last != null) {
                            considerLocation(last)
                        }
                        lm.requestLocationUpdates(p, intervalMs.toLong().coerceAtLeast(250L), 0f, this, Looper.getMainLooper())
                    }
                }
                pressureSensor?.let { s ->
                    sm?.registerListener(this, s, SensorManager.SENSOR_DELAY_NORMAL)
                }
                updatesActive = true
            } catch (_: Throwable) {
            }
        }
        return true
    }

    @UsedByGodot
    fun stopLocationUpdates() {
        val act = activity ?: return
        act.runOnUiThread {
            runCatching { locationManager?.removeUpdates(this) }
            runCatching { sensorManager?.unregisterListener(this) }
            updatesActive = false
        }
    }

    @UsedByGodot
    fun isLocationRunning(): Boolean = updatesActive

    @UsedByGodot
    fun hasBarometer(): Boolean {
        val c = ctx() ?: return false
        val sm = c.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return false
        return sm.getDefaultSensor(Sensor.TYPE_PRESSURE) != null
    }

    @UsedByGodot
    fun getPressureHpa(): Float = latestPressureHpa

    @UsedByGodot
    fun getLastLocation(): Dictionary {
        val out = Dictionary()
        val c = ctx()
        if (c != null && !updatesActive && hasLocationPermission(c)) {
            startLocationUpdates(500)
        }
        val loc = latestLocation
        if (loc == null) {
            out["ok"] = false
            out["has_perm"] = c?.let { hasLocationPermission(it) } ?: false
            return out
        }
        out["ok"] = true
        out["lat"] = loc.latitude
        out["lon"] = loc.longitude
        out["alt"] = if (loc.hasAltitude()) loc.altitude else 0.0
        out["accuracy"] = if (loc.hasAccuracy()) loc.accuracy else 25.0f
        out["provider"] = (loc.provider ?: "gnss").uppercase()
        out["age_ms"] = (System.currentTimeMillis() - loc.time).coerceAtLeast(0L)
        return out
    }

    @UsedByGodot
    fun saveToDownloads(filename: String, content: String): String {
        val c = ctx() ?: return "ERR:no_context"
        return try {
            val cleanName = filename.substringAfterLast('/')
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = c.contentResolver
                val relPath = Environment.DIRECTORY_DOWNLOADS + "/CampusNav/"
                // Replace existing file with same name cleanly
                val sel = "${MediaStore.Downloads.DISPLAY_NAME}=? AND ${MediaStore.Downloads.RELATIVE_PATH}=?"
                resolver.delete(MediaStore.Downloads.EXTERNAL_CONTENT_URI, sel, arrayOf(cleanName, relPath))

                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, cleanName)
                    put(MediaStore.Downloads.MIME_TYPE, "application/json")
                    put(MediaStore.Downloads.RELATIVE_PATH, relPath)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: return "ERR:mediastore_insert_failed"
                resolver.openOutputStream(uri)?.use { it.write(content.toByteArray(Charsets.UTF_8)) }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                "OK:Downloads/CampusNav/$cleanName"
            } else {
                @Suppress("DEPRECATION")
                val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "CampusNav")
                dir.mkdirs()
                val f = File(dir, cleanName)
                f.writeText(content, Charsets.UTF_8)
                "OK:${f.absolutePath}"
            }
        } catch (t: Throwable) {
            "ERR:${t.message ?: "write_failed"}"
        }
    }

    @UsedByGodot
    fun readFromDownloads(filename: String): String {
        val c = ctx() ?: return ""
        val cleanName = filename.substringAfterLast('/')
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = c.contentResolver
                val proj = arrayOf(MediaStore.Downloads._ID, MediaStore.Downloads.RELATIVE_PATH)
                val sel = "${MediaStore.Downloads.DISPLAY_NAME}=?"
                val sort = "${MediaStore.Downloads.DATE_MODIFIED} DESC"
                resolver.query(MediaStore.Downloads.EXTERNAL_CONTENT_URI, proj, sel, arrayOf(cleanName), sort)?.use { cur ->
                    if (cur.moveToFirst()) {
                        val id = cur.getLong(cur.getColumnIndexOrThrow(MediaStore.Downloads._ID))
                        val uri = Uri.withAppendedPath(MediaStore.Downloads.EXTERNAL_CONTENT_URI, id.toString())
                        return resolver.openInputStream(uri)?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
                    }
                }
                ""
            } else {
                @Suppress("DEPRECATION")
                val f = File(File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "CampusNav"), cleanName)
                if (f.exists()) f.readText(Charsets.UTF_8) else ""
            }
        } catch (_: Throwable) {
            ""
        }
    }

    @UsedByGodot
    fun shareGraphJson(filename: String, content: String, title: String): Boolean {
        val act = activity ?: return false
        return try {
            val saved = saveToDownloads(filename, content)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_SUBJECT, filename)
                putExtra(Intent.EXTRA_TEXT, content)
            }
            if (saved.startsWith("OK:") && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = act.contentResolver
                val sel = "${MediaStore.Downloads.DISPLAY_NAME}=?"
                resolver.query(MediaStore.Downloads.EXTERNAL_CONTENT_URI, arrayOf(MediaStore.Downloads._ID), sel, arrayOf(filename.substringAfterLast('/')), "${MediaStore.Downloads.DATE_MODIFIED} DESC")?.use { cur ->
                    if (cur.moveToFirst()) {
                        val id = cur.getLong(cur.getColumnIndexOrThrow(MediaStore.Downloads._ID))
                        val uri = Uri.withAppendedPath(MediaStore.Downloads.EXTERNAL_CONTENT_URI, id.toString())
                        intent.type = "application/json"
                        intent.putExtra(Intent.EXTRA_STREAM, uri)
                        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                }
            }
            act.startActivity(Intent.createChooser(intent, title))
            true
        } catch (_: Throwable) {
            false
        }
    }

    @Synchronized
    private fun considerLocation(loc: Location) {
        val cur = latestLocation
        if (cur == null) {
            latestLocation = loc
            return
        }
        val ageDiffMs = loc.time - cur.time
        val isMuchNewer = ageDiffMs > 4000L
        val isMoreAccurate = (!cur.hasAccuracy() || (loc.hasAccuracy() && loc.accuracy <= cur.accuracy + 2.0f))
        if (isMuchNewer || isMoreAccurate) {
            latestLocation = loc
        }
    }

    override fun onLocationChanged(location: Location) {
        considerLocation(location)
    }

    @Deprecated("Deprecated in Android API 29")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

    override fun onProviderEnabled(provider: String) {}

    override fun onProviderDisabled(provider: String) {}

    override fun onSensorChanged(event: SensorEvent?) {
        if (event?.sensor?.type == Sensor.TYPE_PRESSURE && event.values.isNotEmpty()) {
            latestPressureHpa = event.values[0]
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
}
