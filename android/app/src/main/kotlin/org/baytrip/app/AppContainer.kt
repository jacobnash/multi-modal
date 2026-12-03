package org.baytrip.app

import android.content.Context
import kotlinx.serialization.builtins.ListSerializer
import okhttp3.OkHttpClient
import org.baytrip.app.map.MapLibreTripMap
import org.baytrip.app.ui.TripMapRenderer
import org.baytrip.core.BackendConfig
import org.baytrip.core.BackendJson
import org.baytrip.core.Geocoder
import org.baytrip.core.GraphQLTripPlannerClient
import org.baytrip.core.OperatorFilter
import org.baytrip.core.PeliasGeocoder
import org.baytrip.core.TripPlannerApi
import java.util.concurrent.TimeUnit

/** Everything the screens need from outside. Tests put fakes here. */
interface AppContainer {
    val api: TripPlannerApi
    val geocoder: Geocoder
    val settings: SettingsStore
    val operators: List<OperatorFilter>
    val location: LocationProvider
    val mapRenderer: TripMapRenderer

    /** Milliseconds to wait after the last key stroke before asking the geocoder. */
    val autocompleteDebounceMillis: Long get() = 300
    val clock: () -> Long get() = System::currentTimeMillis
}

/** Files shipped with the app (src/main/assets). */
object BundledAssets {
    /** Default backend addresses: a stack on the machine that runs the emulator. */
    fun backendConfig(context: Context): BackendConfig =
        BackendJson.decodeFromString(BackendConfig.serializer(), read(context, "config.json"))

    /** `OPERATOR_FILTERS` of `.env`; a test keeps the two equal. */
    fun operators(context: Context): List<OperatorFilter> =
        BackendJson.decodeFromString(ListSerializer(OperatorFilter.serializer()), read(context, "operators.json"))

    private fun read(context: Context, name: String): String =
        context.assets.open(name).bufferedReader().use { it.readText() }
}

/** The real thing: OkHttp, shared preferences, the platform location service, MapLibre. */
class ProductionContainer(context: Context) : AppContainer {
    private val appContext = context.applicationContext

    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .addInterceptor(CleartextGuard)
        .connectTimeout(10, TimeUnit.SECONDS)
        // A leg swap plans the trip in several pieces; the router can take a while.
        .readTimeout(60, TimeUnit.SECONDS)
        .build()

    private val transport = OkHttpTransport(httpClient)

    override val settings: SettingsStore =
        PreferencesSettingsStore(appContext, BundledAssets.backendConfig(appContext))
    override val operators: List<OperatorFilter> = BundledAssets.operators(appContext)
    override val api: TripPlannerApi = GraphQLTripPlannerClient(transport) { settings.backendConfig }
    override val geocoder: Geocoder = PeliasGeocoder(transport) { settings.backendConfig }
    override val location: LocationProvider = PlatformLocationProvider(appContext)
    override val mapRenderer: TripMapRenderer = MapLibreTripMap(httpClient)
}
