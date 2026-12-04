package org.baytrip.app

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.baytrip.core.BackendConfig
import org.baytrip.core.BackendJson
import org.baytrip.core.HttpRequest
import org.baytrip.core.HttpResponse
import org.baytrip.core.HttpTransport
import org.baytrip.core.LatLon
import org.baytrip.core.RiderSettings
import java.io.IOException
import kotlin.coroutines.resume

// ---------------------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------------------

/**
 * Refuses unencrypted requests to hosts that are not on the local network.
 * The manifest permits cleartext traffic so that a self-hosted backend on the
 * LAN can be used (see res/xml/network_security_config.xml); this narrows it
 * down to exactly that.
 */
object CleartextGuard : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val url = chain.request().url
        if (!url.isHttps && !BackendConfig.isLocalHost(url.host)) {
            throw IOException("Refusing unencrypted connection to ${url.host}. Use https:// for servers outside your local network.")
        }
        return chain.proceed(chain.request())
    }
}

class OkHttpTransport(private val client: OkHttpClient) : HttpTransport {
    override suspend fun execute(request: HttpRequest): HttpResponse = withContext(Dispatchers.IO) {
        val contentType = request.headers["Content-Type"] ?: "application/json"
        val builder = Request.Builder().url(request.url)
        for ((name, value) in request.headers) {
            if (!name.equals("Content-Type", ignoreCase = true)) builder.header(name, value)
        }
        builder.method(request.method, request.body?.toRequestBody(contentType.toMediaType()))
        client.newCall(builder.build()).execute().use { response ->
            HttpResponse(response.code, response.body.string())
        }
    }
}

// ---------------------------------------------------------------------------
// Stored settings
// ---------------------------------------------------------------------------

interface SettingsStore {
    var riderSettings: RiderSettings
    var backendConfig: BackendConfig

    /** The addresses shipped with the app. */
    val defaultBackendConfig: BackendConfig
}

/** Keeps the settings as JSON in the app's private preferences. */
class PreferencesSettingsStore(context: Context, override val defaultBackendConfig: BackendConfig) : SettingsStore {
    private val preferences = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    @Volatile
    private var cachedRider: RiderSettings = load(KEY_RIDER) { BackendJson.decodeFromString(RiderSettings.serializer(), it) }
        ?: RiderSettings()

    @Volatile
    private var cachedBackend: BackendConfig = load(KEY_BACKEND) { BackendJson.decodeFromString(BackendConfig.serializer(), it) }
        ?: defaultBackendConfig

    override var riderSettings: RiderSettings
        get() = cachedRider
        set(value) {
            cachedRider = value
            preferences.edit().putString(KEY_RIDER, BackendJson.encodeToString(RiderSettings.serializer(), value)).apply()
        }

    override var backendConfig: BackendConfig
        get() = cachedBackend
        set(value) {
            cachedBackend = value
            // The defaults are not stored, so that an app update with new defaults reaches
            // everyone who has not chosen addresses of their own.
            if (value == defaultBackendConfig) {
                preferences.edit().remove(KEY_BACKEND).apply()
            } else {
                preferences.edit().putString(KEY_BACKEND, BackendJson.encodeToString(BackendConfig.serializer(), value)).apply()
            }
        }

    /** Settings written by another version of the app that can not be read fall back to the defaults. */
    private fun <T> load(key: String, decode: (String) -> T): T? {
        val text = preferences.getString(key, null) ?: return null
        return try {
            decode(text)
        } catch (e: RuntimeException) {
            null
        }
    }

    private companion object {
        const val KEY_RIDER = "riderSettings"
        const val KEY_BACKEND = "backendConfig"
    }
}

// ---------------------------------------------------------------------------
// Location
// ---------------------------------------------------------------------------

interface LocationProvider {
    /** True if the rider allowed the app to use the location. */
    fun hasPermission(): Boolean

    /** Where the device is, or `null` if that can not be found out in reasonable time. */
    suspend fun currentLocation(): LatLon?
}

/**
 * The platform's own location service, so that the app does not depend on
 * Google Play services.
 */
class PlatformLocationProvider(private val context: Context) : LocationProvider {
    override fun hasPermission(): Boolean =
        context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    @SuppressLint("MissingPermission")
    override suspend fun currentLocation(): LatLon? {
        if (!hasPermission()) return null
        val manager = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return null
        val providers = manager.getProviders(true)
        if (providers.isEmpty()) return null

        // A recent fix is good enough to start a trip from, and immediate.
        val now = System.currentTimeMillis()
        val recent = providers.mapNotNull { runCatching { manager.getLastKnownLocation(it) }.getOrNull() }
            .filter { now - it.time < RECENT_MILLIS }
            .minByOrNull { it.accuracy }
        if (recent != null) return LatLon(recent.latitude, recent.longitude)

        val provider = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
            .let { preferred ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && LocationManager.FUSED_PROVIDER in providers) {
                    LocationManager.FUSED_PROVIDER
                } else {
                    preferred.lastOrNull { it in providers } ?: providers.first()
                }
            }
        val fresh = withTimeoutOrNull(FIX_TIMEOUT_MILLIS) { singleFix(manager, provider) }
        return fresh?.let { LatLon(it.latitude, it.longitude) }
    }

    @SuppressLint("MissingPermission")
    private suspend fun singleFix(manager: LocationManager, provider: String): Location? =
        suspendCancellableCoroutine { continuation ->
            val listener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    manager.removeUpdates(this)
                    if (continuation.isActive) continuation.resume(location)
                }

                override fun onProviderDisabled(provider: String) {
                    manager.removeUpdates(this)
                    if (continuation.isActive) continuation.resume(null)
                }

                override fun onProviderEnabled(provider: String) = Unit

                @Deprecated("Deprecated in the platform, still called before API 29")
                override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
            }
            continuation.invokeOnCancellation { manager.removeUpdates(listener) }
            try {
                manager.requestLocationUpdates(provider, 0L, 0f, listener, Looper.getMainLooper())
            } catch (e: RuntimeException) {
                if (continuation.isActive) continuation.resume(null)
            }
        }

    private companion object {
        const val RECENT_MILLIS = 2 * 60 * 1000L
        const val FIX_TIMEOUT_MILLIS = 15_000L
    }
}
