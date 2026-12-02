package org.baytrip.core

/** Google encoded polylines, precision 5 (`legGeometry.points`). */
object Polyline {
    /**
     * Decodes as many complete points as the text holds. Decoding stops at the
     * first character that can not be part of a polyline, so a shortened
     * geometry (as in docs/api-samples) gives the points before the cut.
     */
    fun decode(encoded: String?): List<LatLon> {
        if (encoded.isNullOrEmpty()) return emptyList()
        val points = ArrayList<LatLon>(encoded.length / 4)
        var index = 0
        var lat = 0L
        var lon = 0L
        while (index < encoded.length) {
            val (dLat, afterLat) = readValue(encoded, index) ?: break
            val (dLon, afterLon) = readValue(encoded, afterLat) ?: break
            lat += dLat
            lon += dLon
            index = afterLon
            points.add(LatLon(lat / 1e5, lon / 1e5))
        }
        return points
    }

    /** Reads one signed value starting at [start]; `null` if the text ends or is invalid there. */
    private fun readValue(text: String, start: Int): Pair<Long, Int>? {
        var index = start
        var result = 0L
        var shift = 0
        while (true) {
            if (index >= text.length || shift > 60) return null
            val chunk = text[index].code - 63
            if (chunk < 0 || chunk > 63) return null
            index++
            result = result or ((chunk and 0x1f).toLong() shl shift)
            shift += 5
            if (chunk < 0x20) break
        }
        val value = if (result and 1L != 0L) (result shr 1).inv() else result shr 1
        return value to index
    }

    fun encode(points: List<LatLon>): String {
        val out = StringBuilder()
        var prevLat = 0L
        var prevLon = 0L
        for (p in points) {
            val lat = Math.round(p.lat * 1e5)
            val lon = Math.round(p.lon * 1e5)
            writeValue(lat - prevLat, out)
            writeValue(lon - prevLon, out)
            prevLat = lat
            prevLon = lon
        }
        return out.toString()
    }

    private fun writeValue(value: Long, out: StringBuilder) {
        var v = if (value < 0) (value shl 1).inv() else value shl 1
        while (v >= 0x20) {
            out.append((((v and 0x1f) or 0x20) + 63).toInt().toChar())
            v = v shr 5
        }
        out.append((v + 63).toInt().toChar())
    }
}
