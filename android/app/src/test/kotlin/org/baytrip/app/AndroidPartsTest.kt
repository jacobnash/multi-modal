package org.baytrip.app

import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.baytrip.core.BackendConfig
import org.baytrip.core.BikeType
import org.baytrip.core.RiderSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.IOException

/** The files shipped with the app must match the project's settings. */
@RunWith(RobolectricTestRunner::class)
class BundledAssetsTest {
    private val context get() = RuntimeEnvironment.getApplication()

    @Test
    fun `bundled operators equal OPERATOR_FILTERS in env`() {
        assertEquals(Samples.operators, BundledAssets.operators(context))
        assertEquals(12, BundledAssets.operators(context).size)
    }

    @Test
    fun `bundled backend is the hosted one, with every service on one host`() {
        val config = BundledAssets.backendConfig(context)
        val host = "https://trip.nash.engineering"
        assertEquals(BackendConfig(host, host, host), config)
        assertEquals("$host/otp/routers/default/index/graphql", config.graphQLEndpoint)
        assertEquals("$host/v1/autocomplete?text=a", config.geocoderUrl("autocomplete", listOf("text" to "a")))
        assertEquals("$host/styles/bicycle/{z}/{x}/{y}.png", config.tileUrlTemplate(highDensity = false))
        for (url in listOf(config.tripPlanningBaseUrl, config.geocoderBaseUrl, config.mapTilesBaseUrl)) {
            assertEquals(null, BackendConfig.problemWith(url))
        }
        assertEquals(config, ProductionContainer(context).settings.backendConfig)
    }

    @Test
    fun `going back to the defaults stores nothing, so new defaults reach the rider`() {
        val old = BackendConfig.LOCAL_EMULATOR
        val store = PreferencesSettingsStore(context, old)
        store.backendConfig = old.copy(tripPlanningBaseUrl = "http://192.168.1.20:8085")
        // An own address survives an update that changes the defaults ...
        val hosted = BundledAssets.backendConfig(context)
        assertEquals("http://192.168.1.20:8085", PreferencesSettingsStore(context, hosted).backendConfig.tripPlanningBaseUrl)
        // ... until the rider goes back to the defaults.
        store.backendConfig = old
        assertEquals(hosted, PreferencesSettingsStore(context, hosted).backendConfig)
    }

    @Test
    fun `settings survive a restart`() {
        val defaults = BundledAssets.backendConfig(context)
        val store = PreferencesSettingsStore(context, defaults)
        assertEquals(RiderSettings(), store.riderSettings)
        assertEquals(defaults, store.backendConfig)

        val settings = RiderSettings(ownBike = true).withBikeType(BikeType.EBIKE).withOperator("1:SF", enabled = false)
        store.riderSettings = settings
        store.backendConfig = defaults.copy(tripPlanningBaseUrl = "http://192.168.1.20:8085")

        val reopened = PreferencesSettingsStore(context, defaults)
        assertEquals(settings, reopened.riderSettings)
        assertEquals("http://192.168.1.20:8085", reopened.backendConfig.tripPlanningBaseUrl)
        assertEquals(defaults, reopened.defaultBackendConfig)
    }

    @Test
    fun `unreadable stored settings fall back to the defaults`() {
        context.getSharedPreferences("settings", 0).edit().putString("riderSettings", "{not json").putString("backendConfig", "[]").commit()
        val store = PreferencesSettingsStore(context, BundledAssets.backendConfig(context))
        assertEquals(RiderSettings(), store.riderSettings)
        assertEquals(store.defaultBackendConfig, store.backendConfig)
    }
}

/** Plain HTTP is only let through to the local network. */
class CleartextGuardTest {
    /** Answers every request that gets past the guard, without a network. */
    private val client = OkHttpClient.Builder()
        .addInterceptor(CleartextGuard)
        .addInterceptor(Interceptor { chain ->
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
                .body("ok".toResponseBody()).build()
        })
        .build()

    private fun get(url: String): Int = client.newCall(Request.Builder().url(url).build()).execute().use { it.code }

    @Test
    fun `local addresses and https pass`() {
        assertEquals(200, get("http://10.0.2.2:8085/otp/routers/default/index/graphql"))
        assertEquals(200, get("http://192.168.1.20:7070/styles/bicycle/12/655/1583.png"))
        assertEquals(200, get("http://localhost:4000/v1/autocomplete?text=a"))
        assertEquals(200, get("https://trips.example.org/otp/routers/default/index/graphql"))
    }

    @Test
    fun `plain http to the internet is refused`() {
        for (url in listOf("http://trips.example.org/", "http://8.8.8.8:8085/")) {
            try {
                get(url)
                fail("$url should have been refused")
            } catch (e: IOException) {
                assertTrue(e.message!!.startsWith("Refusing unencrypted connection"))
            }
        }
    }
}

/** The app as it is wired up in the manifest, with only the outside world replaced. */
class TestApplication : BayTripApplication() {
    override val container: TestContainer by lazy { TestContainer() }
}

@RunWith(RobolectricTestRunner::class)
@Config(application = TestApplication::class)
class MainActivityTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun `the activity starts and plans a trip`() {
        val container = (compose.activity.application as TestApplication).container
        compose.onNodeWithText("multi-modal").assertExists()
        compose.onNodeWithTag("originField").performTextInput("Embarcadero")
        compose.onNodeWithTag("suggestion-0").performClick()
        compose.onNodeWithTag("destinationField").performTextInput("1825 s grant")
        compose.onNodeWithTag("suggestion-0").performClick()
        compose.onNodeWithTag("searchButton").performClick()
        compose.onNodeWithTag("itinerary-0").assertExists()
        assertEquals(1, container.backend.planVariables.size)
    }
}
