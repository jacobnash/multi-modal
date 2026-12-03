package org.baytrip.app

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import org.baytrip.core.BackendConfig
import org.baytrip.core.BackendException
import org.baytrip.core.BoundingBox
import org.baytrip.core.Itinerary
import org.baytrip.core.LatLon
import org.baytrip.core.LegSwap
import org.baytrip.core.MapDock
import org.baytrip.core.OperatorFilter
import org.baytrip.core.Plan
import org.baytrip.core.PlanRequest
import org.baytrip.core.PlaceSuggestion
import org.baytrip.core.RiderSettings
import org.baytrip.core.TripPlace
import org.baytrip.core.TripTime
import java.io.IOException
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneOffset

enum class Screen { SEARCH, OPTIONS, RESULTS, DETAIL, MAP, BACKEND }

enum class TimeMode(val label: String) {
    NOW("Leave now"),
    LEAVE_AT("Leave at"),
    ARRIVE_BY("Arrive by"),
}

enum class PlaceField { ORIGIN, DESTINATION }

/** What is in one of the two place fields: the text, and the place once one is chosen. */
data class PlaceInput(
    val text: String = "",
    val place: TripPlace? = null,
    val isCurrentLocation: Boolean = false,
)

sealed interface ResultsState {
    data object Idle : ResultsState
    data object Loading : ResultsState
    data class Loaded(val plan: Plan) : ResultsState
    data class Failed(val message: String) : ResultsState
}

/** The trip that was asked for; a leg swap re-plans exactly this. */
data class PlannedQuery(val origin: TripPlace, val destination: TripPlace, val time: TripTime)

data class TripUiState(
    val backStack: List<Screen> = listOf(Screen.SEARCH),
    val origin: PlaceInput = PlaceInput(),
    val destination: PlaceInput = PlaceInput(),
    val activeField: PlaceField? = null,
    val suggestions: List<PlaceSuggestion> = emptyList(),
    val locating: Boolean = false,
    val timeMode: TimeMode = TimeMode.NOW,
    /** The moment chosen for "leave at" / "arrive by", epoch milliseconds. */
    val chosenTimeMillis: Long = 0,
    val settings: RiderSettings = RiderSettings(),
    val operators: List<OperatorFilter> = emptyList(),
    val backend: BackendConfig,
    val defaultBackend: BackendConfig,
    val query: PlannedQuery? = null,
    val results: ResultsState = ResultsState.Idle,
    /** Set while an adjusted trip is shown. */
    val legSwap: LegSwap? = null,
    /** The suggestions before the leg swap, for "Back to original". */
    val originalPlan: Plan? = null,
    val selectedItinerary: Int? = null,
    val docks: List<MapDock> = emptyList(),
    /** A short notice to show once. */
    val message: String? = null,
) {
    val screen: Screen get() = backStack.last()
    val itineraries: List<Itinerary> get() = (results as? ResultsState.Loaded)?.plan?.itineraries.orEmpty()
    val selected: Itinerary? get() = selectedItinerary?.let { itineraries.getOrNull(it) }
    val canSearch: Boolean get() = origin.place != null && destination.place != null && results != ResultsState.Loading
}

class TripViewModel(private val container: AppContainer) : ViewModel() {
    private val api get() = container.api
    private val geocoder get() = container.geocoder
    private val store get() = container.settings

    private val _state = MutableStateFlow(
        TripUiState(
            chosenTimeMillis = container.clock(),
            settings = store.riderSettings,
            operators = container.operators,
            backend = store.backendConfig,
            defaultBackend = store.defaultBackendConfig,
        ),
    )
    val state: StateFlow<TripUiState> = _state.asStateFlow()

    private var autocompleteJob: Job? = null
    private var planJob: Job? = null
    private var docksJob: Job? = null
    private var docksLoadedAt = 0L

    // -- Navigation ----------------------------------------------------------

    fun open(screen: Screen) {
        _state.update { it.copy(backStack = it.backStack + screen, activeField = null, suggestions = emptyList()) }
        if (screen == Screen.MAP || screen == Screen.DETAIL) loadDocks()
    }

    /** Goes one screen back. False if there is nowhere to go back to. */
    fun back(): Boolean {
        val current = _state.value
        if (current.backStack.size <= 1) return false
        _state.update {
            it.copy(
                backStack = it.backStack.dropLast(1),
                selectedItinerary = if (it.screen == Screen.DETAIL) null else it.selectedItinerary,
            )
        }
        return true
    }

    fun messageShown() = _state.update { it.copy(message = null) }

    // -- Places --------------------------------------------------------------

    fun onPlaceTextChanged(field: PlaceField, text: String) {
        _state.update { it.withInput(field, PlaceInput(text = text)).copy(activeField = field) }
        autocompleteJob?.cancel()
        if (text.isBlank()) {
            _state.update { it.copy(suggestions = emptyList()) }
            return
        }
        autocompleteJob = viewModelScope.launch {
            if (container.autocompleteDebounceMillis > 0) delay(container.autocompleteDebounceMillis)
            val focus = _state.value.let { s ->
                (if (field == PlaceField.ORIGIN) s.destination.place else s.origin.place)?.let { LatLon(it.lat, it.lon) }
            }
            val found = try {
                geocoder.autocomplete(text, focus)
            } catch (e: CancellationException) {
                throw e
            } catch (e: BackendException) {
                _state.update { it.copy(message = e.message) }
                emptyList()
            } catch (e: IOException) {
                _state.update { it.copy(message = "Could not reach the place search at ${it.backend.geocoderBaseUrl}.") }
                emptyList()
            }
            // Only if the rider has not typed on in the meantime.
            _state.update { s ->
                if (s.activeField == field && s.input(field).text == text) s.copy(suggestions = found) else s
            }
        }
    }

    fun onSuggestionChosen(suggestion: PlaceSuggestion) {
        val field = _state.value.activeField ?: return
        autocompleteJob?.cancel()
        _state.update {
            it.withInput(field, PlaceInput(text = suggestion.name, place = suggestion.tripPlace))
                .copy(activeField = null, suggestions = emptyList())
        }
    }

    fun dismissSuggestions() {
        autocompleteJob?.cancel()
        _state.update { it.copy(activeField = null, suggestions = emptyList()) }
    }

    fun swapPlaces() = _state.update {
        it.copy(origin = it.destination, destination = it.origin, activeField = null, suggestions = emptyList())
    }

    /** Uses where the device is as the start. The permission must have been granted. */
    fun useCurrentLocation() {
        if (_state.value.locating) return
        _state.update { it.copy(locating = true, activeField = null, suggestions = emptyList()) }
        viewModelScope.launch {
            val position = try {
                container.location.currentLocation()
            } catch (e: CancellationException) {
                throw e
            } catch (e: RuntimeException) {
                null
            }
            _state.update { s ->
                when {
                    position == null -> s.copy(
                        locating = false,
                        message = "Your location could not be found. Check that location is switched on, or type a start.",
                    )
                    !BoundingBox.BAY_AREA.contains(position.lat, position.lon) -> s.copy(
                        locating = false,
                        message = "You are outside the area this planner covers. Type a start instead.",
                    )
                    else -> s.copy(
                        locating = false,
                        origin = PlaceInput(
                            text = CURRENT_LOCATION,
                            place = TripPlace(CURRENT_LOCATION, position.lat, position.lon),
                            isCurrentLocation = true,
                        ),
                    )
                }
            }
        }
    }

    fun locationPermissionDenied() = _state.update {
        it.copy(message = "Without the location permission, type where you start.")
    }

    // -- Time ----------------------------------------------------------------

    fun setTimeMode(mode: TimeMode) = _state.update {
        // "Leave at" starts from now rather than from a stale moment.
        val stale = it.timeMode == TimeMode.NOW && mode != TimeMode.NOW
        it.copy(timeMode = mode, chosenTimeMillis = if (stale) container.clock() else it.chosenTimeMillis)
    }

    fun setChosenTime(epochMillis: Long) = _state.update { it.copy(chosenTimeMillis = epochMillis) }

    // -- Options -------------------------------------------------------------

    fun updateSettings(change: (RiderSettings) -> RiderSettings) {
        val updated = change(_state.value.settings)
        store.riderSettings = updated
        _state.update { it.copy(settings = updated) }
    }

    /** Saves the addresses if all are usable. Returns false and changes nothing otherwise. */
    fun saveBackend(config: BackendConfig): Boolean {
        val urls = listOf(config.tripPlanningBaseUrl, config.geocoderBaseUrl, config.mapTilesBaseUrl)
        if (urls.any { BackendConfig.problemWith(it) != null }) return false
        val normalized = BackendConfig(
            BackendConfig.normalize(config.tripPlanningBaseUrl),
            BackendConfig.normalize(config.geocoderBaseUrl),
            BackendConfig.normalize(config.mapTilesBaseUrl),
        )
        store.backendConfig = normalized
        docksLoadedAt = 0
        _state.update { it.copy(backend = normalized, docks = emptyList()) }
        return true
    }

    // -- Planning ------------------------------------------------------------

    fun search() {
        val s = _state.value
        val origin = s.origin.place
        val destination = s.destination.place
        if (origin == null || destination == null) {
            _state.update {
                it.copy(message = if (origin == null) "Choose a start from the suggestions." else "Choose a destination from the suggestions.")
            }
            return
        }
        // "Leave now" is fixed to this moment, so that a later leg swap re-plans the same trip.
        val time = when (s.timeMode) {
            TimeMode.NOW -> TripTime.LeaveAt(container.clock())
            TimeMode.LEAVE_AT -> TripTime.LeaveAt(s.chosenTimeMillis)
            TimeMode.ARRIVE_BY -> TripTime.ArriveBy(s.chosenTimeMillis)
        }
        _state.update {
            it.copy(
                query = PlannedQuery(origin, destination, time),
                legSwap = null,
                originalPlan = null,
                selectedItinerary = null,
                activeField = null,
                suggestions = emptyList(),
                backStack = listOf(Screen.SEARCH, Screen.RESULTS),
            )
        }
        plan(legSwap = null)
    }

    fun retry() = plan(_state.value.legSwap)

    /** Re-plans the trip with one part done differently. */
    fun applyLegSwap(swap: LegSwap) {
        val s = _state.value
        val original = s.originalPlan ?: (s.results as? ResultsState.Loaded)?.plan ?: return
        _state.update {
            it.copy(
                legSwap = swap,
                originalPlan = original,
                selectedItinerary = null,
                backStack = listOf(Screen.SEARCH, Screen.RESULTS),
            )
        }
        plan(swap)
    }

    /** Shows the suggestions from before the leg swap again, without asking the backend. */
    fun backToOriginal() {
        planJob?.cancel()
        _state.update {
            it.copy(
                legSwap = null,
                originalPlan = null,
                results = it.originalPlan?.let(ResultsState::Loaded) ?: it.results,
                selectedItinerary = null,
                backStack = listOf(Screen.SEARCH, Screen.RESULTS),
            )
        }
    }

    fun openItinerary(index: Int) {
        if (_state.value.itineraries.getOrNull(index) == null) return
        _state.update { it.copy(selectedItinerary = index) }
        open(Screen.DETAIL)
    }

    private fun plan(legSwap: LegSwap?) {
        val s = _state.value
        val query = s.query ?: return
        val variables = PlanRequest.variables(
            origin = query.origin,
            destination = query.destination,
            time = query.time,
            settings = s.settings,
            operators = s.operators,
            nowEpochMillis = container.clock(),
            legSwap = legSwap,
        )
        planJob?.cancel()
        _state.update { it.copy(results = ResultsState.Loading) }
        planJob = viewModelScope.launch {
            val result = try {
                ResultsState.Loaded(api.plan(variables))
            } catch (e: CancellationException) {
                throw e
            } catch (e: BackendException) {
                ResultsState.Failed(e.message ?: "The trip planner did not answer.")
            } catch (e: IOException) {
                ResultsState.Failed(
                    "Could not reach the trip planner at ${_state.value.backend.tripPlanningBaseUrl}. " +
                        "Check your connection and the address under Settings.",
                )
            }
            _state.update { it.copy(results = result) }
        }
    }

    // -- Map -----------------------------------------------------------------

    /** Bay Wheels docks with live counts; refreshed at most once a minute. */
    fun loadDocks() {
        val now = container.clock()
        if (docksJob?.isActive == true || (docksLoadedAt != 0L && now - docksLoadedAt < DOCK_REFRESH_MILLIS)) return
        docksJob = viewModelScope.launch {
            try {
                val docks = MapDock.of(api.bikeRentalStations())
                docksLoadedAt = container.clock()
                _state.update { it.copy(docks = docks) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: BackendException) {
                // The map is still useful without docks.
            } catch (e: IOException) {
                // Same.
            }
        }
    }

    private fun TripUiState.input(field: PlaceField) = if (field == PlaceField.ORIGIN) origin else destination

    private fun TripUiState.withInput(field: PlaceField, input: PlaceInput) =
        if (field == PlaceField.ORIGIN) copy(origin = input) else copy(destination = input)

    companion object {
        const val CURRENT_LOCATION = "Current location"
        private const val DOCK_REFRESH_MILLIS = 60_000L

        fun factory(container: AppContainer): ViewModelProvider.Factory = viewModelFactory {
            initializer { TripViewModel(container) }
        }
    }
}

/** Date and time pickers work with a calendar day and a time of day in the planner's time zone. */
object PlannerClock {
    /** The planner-zone day of a moment, as UTC midnight (what Material's date picker uses). */
    fun dayAsUtcMillis(epochMillis: Long): Long =
        Instant.ofEpochMilli(epochMillis).atZone(PlanRequest.TIME_ZONE).toLocalDate()
            .atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    fun hour(epochMillis: Long): Int = Instant.ofEpochMilli(epochMillis).atZone(PlanRequest.TIME_ZONE).hour

    fun minute(epochMillis: Long): Int = Instant.ofEpochMilli(epochMillis).atZone(PlanRequest.TIME_ZONE).minute

    /** The moment of a picked day (UTC midnight) and time of day in the planner's time zone. */
    fun combine(dayUtcMillis: Long, hour: Int, minute: Int): Long {
        val day: LocalDate = Instant.ofEpochMilli(dayUtcMillis).atZone(ZoneOffset.UTC).toLocalDate()
        return day.atTime(LocalTime.of(hour, minute)).atZone(PlanRequest.TIME_ZONE).toInstant().toEpochMilli()
    }
}
