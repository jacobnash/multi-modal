package org.baytrip.app.map

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import okhttp3.OkHttpClient
import org.baytrip.app.ui.TripMapRenderer
import org.baytrip.core.BoundingBox
import org.baytrip.core.MapContent
import org.baytrip.core.MapDock
import org.baytrip.core.MapStop
import org.baytrip.core.MapStyle
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.module.http.HttpRequestUtil
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource

/**
 * The map, drawn by MapLibre (open source, no API key) on the project's own
 * raster tiles. All data comes ready-made from the core module as GeoJSON;
 * this file only hands it to the map.
 *
 * NOT VERIFIED ON A DEVICE: this code compiles against MapLibre Android 13 but
 * could not be run where it was written (no emulator). See android/README.md.
 */
class MapLibreTripMap(private val httpClient: OkHttpClient) : TripMapRenderer {

    @Composable
    override fun Render(content: MapContent, docks: List<MapDock>, tileUrlTemplate: String, modifier: Modifier) {
        val context = LocalContext.current
        val mapView = remember {
            // Tile requests go through the app's HTTP client, and with it through CleartextGuard.
            HttpRequestUtil.setOkHttpClient(httpClient)
            MapLibre.getInstance(context.applicationContext)
            MapView(context).apply { onCreate(null) }
        }
        var map by remember { mutableStateOf<MapLibreMap?>(null) }
        var style by remember { mutableStateOf<Style?>(null) }

        val lifecycle = LocalLifecycleOwner.current.lifecycle
        DisposableEffect(lifecycle, mapView) {
            var started = false
            var resumed = false
            val observer = LifecycleEventObserver { _, event ->
                when (event) {
                    Lifecycle.Event.ON_START -> { mapView.onStart(); started = true }
                    Lifecycle.Event.ON_RESUME -> { mapView.onResume(); resumed = true }
                    Lifecycle.Event.ON_PAUSE -> { mapView.onPause(); resumed = false }
                    Lifecycle.Event.ON_STOP -> { mapView.onStop(); started = false }
                    else -> Unit
                }
            }
            lifecycle.addObserver(observer)
            onDispose {
                lifecycle.removeObserver(observer)
                if (resumed) mapView.onPause()
                if (started) mapView.onStop()
                mapView.onDestroy()
            }
        }

        AndroidView(factory = { mapView }, modifier = modifier)

        LaunchedEffect(mapView, tileUrlTemplate) {
            style = null
            mapView.getMapAsync { m ->
                map = m
                m.setMinZoomPreference(7.0)
                m.setMaxZoomPreference(MapStyle.MAX_ZOOM.toDouble())
                val area = BoundingBox.BAY_AREA
                m.setLatLngBoundsForCameraTarget(LatLngBounds.from(area.maxLat, area.maxLon, area.minLat, area.minLon))
                m.uiSettings.isRotateGesturesEnabled = false
                m.uiSettings.isTiltGesturesEnabled = false
                m.setStyle(Style.Builder().fromJson(MapStyle.rasterStyle(tileUrlTemplate).toString())) { loaded ->
                    addLayers(loaded)
                    style = loaded
                }
            }
        }

        LaunchedEffect(style, content) {
            val loaded = style ?: return@LaunchedEffect
            loaded.getSourceAs<GeoJsonSource>(SOURCE_LINES)?.setGeoJson(content.linesGeoJson())
            loaded.getSourceAs<GeoJsonSource>(SOURCE_STOPS)?.setGeoJson(content.stopsGeoJson())
            map?.let { moveCamera(it, content, context) }
        }

        LaunchedEffect(style, docks) {
            val loaded = style ?: return@LaunchedEffect
            for (label in docks.map { MapDock.countLabel(it.bikesAvailable) }.distinct()) {
                if (loaded.getImage(DOCK_IMAGE_PREFIX + label) == null) {
                    loaded.addImage(DOCK_IMAGE_PREFIX + label, dockBitmap(context, label))
                }
            }
            loaded.getSourceAs<GeoJsonSource>(SOURCE_DOCKS)?.setGeoJson(MapDock.geoJson(docks))
        }
    }

    private fun addLayers(style: Style) {
        style.addSource(GeoJsonSource(SOURCE_LINES))
        style.addSource(GeoJsonSource(SOURCE_STOPS))
        style.addSource(GeoJsonSource(SOURCE_DOCKS))

        val solid = Expression.eq(Expression.get("dotted"), Expression.literal(false))
        val dotted = Expression.eq(Expression.get("dotted"), Expression.literal(true))
        style.addLayer(
            LineLayer("trip-lines-casing", SOURCE_LINES).withFilter(solid).withProperties(
                PropertyFactory.lineColor("#FFFFFF"),
                PropertyFactory.lineWidth(8f),
                PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
                PropertyFactory.lineJoin(Property.LINE_JOIN_ROUND),
            ),
        )
        style.addLayer(
            LineLayer("trip-lines", SOURCE_LINES).withFilter(solid).withProperties(
                PropertyFactory.lineColor(Expression.toColor(Expression.get("color"))),
                PropertyFactory.lineWidth(5f),
                PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
                PropertyFactory.lineJoin(Property.LINE_JOIN_ROUND),
            ),
        )
        style.addLayer(
            LineLayer("trip-lines-walk", SOURCE_LINES).withFilter(dotted).withProperties(
                PropertyFactory.lineColor(Expression.toColor(Expression.get("color"))),
                PropertyFactory.lineWidth(4f),
                PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
                PropertyFactory.lineDasharray(arrayOf(0.1f, 1.8f)),
            ),
        )

        fun stops(id: String, kind: MapStop.Kind, radius: Float, fill: String, stroke: String, minZoom: Float = 0f) =
            CircleLayer(id, SOURCE_STOPS)
                .withFilter(Expression.eq(Expression.get("kind"), Expression.literal(kind.name)))
                .withProperties(
                    PropertyFactory.circleRadius(radius),
                    PropertyFactory.circleColor(fill),
                    PropertyFactory.circleStrokeColor(stroke),
                    PropertyFactory.circleStrokeWidth(2f),
                ).also { it.minZoom = minZoom }
        style.addLayer(stops("stops-intermediate", MapStop.Kind.INTERMEDIATE, 3f, "#FFFFFF", "#555555", minZoom = 11f))
        style.addLayer(stops("stops-transfer", MapStop.Kind.TRANSFER, 5f, "#FFFFFF", "#222222"))
        style.addLayer(stops("stops-origin", MapStop.Kind.ORIGIN, 7f, "#1B7F4B", "#FFFFFF"))
        style.addLayer(stops("stops-destination", MapStop.Kind.DESTINATION, 7f, "#B3261E", "#FFFFFF"))

        // Bay Wheels docks with the number of bikes, when zoomed in.
        style.addLayer(
            SymbolLayer("docks", SOURCE_DOCKS).withProperties(
                PropertyFactory.iconImage(Expression.concat(Expression.literal(DOCK_IMAGE_PREFIX), Expression.get("label"))),
                PropertyFactory.iconAllowOverlap(true),
                PropertyFactory.iconIgnorePlacement(true),
            ).also { it.minZoom = MapStyle.DOCK_MIN_ZOOM.toFloat() },
        )
    }

    private fun moveCamera(map: MapLibreMap, content: MapContent, context: Context) {
        val bounds = content.bounds
        val padding = (40 * context.resources.displayMetrics.density).toInt()
        try {
            if (bounds != null && (bounds.maxLat > bounds.minLat || bounds.maxLon > bounds.minLon)) {
                map.moveCamera(
                    CameraUpdateFactory.newLatLngBounds(
                        LatLngBounds.from(bounds.maxLat, bounds.maxLon, bounds.minLat, bounds.minLon),
                        padding,
                    ),
                )
                return
            }
        } catch (e: RuntimeException) {
            // The view may not be laid out yet; fall through to a fixed position.
        }
        val centre = bounds?.let { LatLng((it.minLat + it.maxLat) / 2, (it.minLon + it.maxLon) / 2) } ?: DOWNTOWN_SF
        map.moveCamera(
            CameraUpdateFactory.newCameraPosition(CameraPosition.Builder().target(centre).zoom(13.5).build()),
        )
    }

    /** A Bay Wheels coloured disc with the number of bikes; no map fonts needed. */
    private fun dockBitmap(context: Context, label: String): Bitmap {
        val density = context.resources.displayMetrics.density
        val size = (26 * density).toInt()
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = 0xFFFFFFFF.toInt()
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        paint.color = if (label == "0") 0xFF8A8A8A.toInt() else 0xFFCC338C.toInt()
        canvas.drawCircle(size / 2f, size / 2f, size / 2f - 1.5f * density, paint)
        paint.color = 0xFFFFFFFF.toInt()
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textAlign = Paint.Align.CENTER
        paint.textSize = (if (label.length > 2) 9 else 12) * density
        canvas.drawText(label, size / 2f, size / 2f - (paint.descent() + paint.ascent()) / 2, paint)
        return bitmap
    }

    private companion object {
        const val SOURCE_LINES = "trip-lines"
        const val SOURCE_STOPS = "trip-stops"
        const val SOURCE_DOCKS = "docks"
        const val DOCK_IMAGE_PREFIX = "dock-"
        val DOWNTOWN_SF = LatLng(37.7749, -122.4194)
    }
}
