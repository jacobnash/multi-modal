package org.baytrip.core

import java.math.BigDecimal
import java.math.RoundingMode

/** Ways of paying the trip-proxy prices a trip for. The first one is the main fare. */
enum class FareMedium(val id: String, val label: String) {
    CASH("cash", "Cash or ticket"),
    CLIPPER("clipper", "Clipper"),
}

/**
 * A price in integer cents. [complete] is false when a transit leg could not
 * be priced, so the real price is this much or more ("from $X").
 */
data class FareTotal(val cents: Long, val complete: Boolean) {
    /** "$12.20" or "from $7.00" */
    val text: String get() = (if (complete) "" else "from ") + Fares.money(cents)
}

/** What one leg charges for one medium. */
data class LegFare(
    val medium: FareMedium,
    val cents: Long,
    /** The medium's name from the backend ("Cash or ticket"), if given. */
    val mediumName: String?,
    /** "single ride", or why nothing is charged. */
    val productName: String?,
)

/** What a trip costs per medium. `null` where no leg is priced for the medium. */
data class FareSummary(val cash: FareTotal?, val clipper: FareTotal?) {
    operator fun get(medium: FareMedium): FareTotal? = if (medium == FareMedium.CASH) cash else clipper

    /**
     * "$12.20 · Clipper $12.05"; one value when both are equal; "from $X" when
     * a transit leg could not be priced; `null` when nothing is known.
     *
     * As in the web UI: the main fare is that of the first medium with a
     * price, the other one follows if its amount or completeness differs. The
     * first medium (cash) is not named.
     */
    val text: String?
        get() {
            val priced = FareMedium.entries.mapNotNull { medium -> this[medium]?.let { medium to it } }
            val (mainMedium, main) = priced.firstOrNull() ?: return null
            val shown = listOf(mainMedium to main) + priced.drop(1).filter { it.second != main }
            return shown.joinToString(" · ") { (medium, total) ->
                if (medium == FareMedium.entries.first()) total.text else "${medium.label} ${total.text}"
            }
        }
}

/** Fares as defined in docs/API.md, "Fares": sums over legs, per medium, in integer cents. */
object Fares {
    const val DISCLAIMER = "Regular adult single-ride fares. Passes and discounts are not included."

    /** "$12.20" */
    fun money(cents: Long): String {
        val value = kotlin.math.abs(cents)
        val rest = value % 100
        return "${if (cents < 0) "-" else ""}$${value / 100}.${if (rest < 10) "0" else ""}$rest"
    }

    /** An amount in major units as delivered by the backend to integer minor units. */
    fun cents(money: Money): Long =
        BigDecimal(money.amount.toString())
            .movePointRight(money.currency?.digits ?: 2)
            .setScale(0, RoundingMode.HALF_UP)
            .longValueExact()

    /** What [leg] charges for [medium]; `null` if the leg has no priced entry for it. */
    fun legFare(leg: Leg, medium: FareMedium): LegFare? {
        val product = leg.fareProducts.orEmpty()
            .mapNotNull { it.product }
            .firstOrNull { it.medium?.id == medium.id && it.price != null }
            ?: return null
        return LegFare(medium, cents(product.price!!), product.medium?.name, product.name)
    }

    fun legFares(leg: Leg): List<LegFare> = FareMedium.entries.mapNotNull { legFare(leg, it) }

    /**
     * The price of an itinerary for a medium: the sum over its transit legs.
     * A transit leg without an entry makes the sum a lower bound
     * (`complete = false`). `null` when no leg is priced for the medium, which
     * includes trips without transit.
     */
    fun total(itinerary: Itinerary, medium: FareMedium): FareTotal? {
        var sum = 0L
        var priced = 0
        var transit = 0
        for (leg in itinerary.legs) {
            if (!leg.isTransit) continue
            transit++
            val fare = legFare(leg, medium) ?: continue
            sum += fare.cents
            priced++
        }
        return if (priced == 0) null else FareTotal(sum, complete = priced == transit)
    }

    fun summary(itinerary: Itinerary): FareSummary =
        FareSummary(total(itinerary, FareMedium.CASH), total(itinerary, FareMedium.CLIPPER))

    /**
     * What one leg costs, as in the web UI: "Fare: $3.00 Cash or ticket · $2.85 Clipper",
     * "Fare: $4.00" when all media cost the same, the reason when nothing is
     * charged ("Free transfer from Muni within 120 min", or "Free"), `null`
     * for legs without a price.
     */
    fun legText(leg: Leg): String? {
        val fares = legFares(leg)
        if (fares.isEmpty()) return null
        if (fares.all { it.cents == 0L }) {
            val reason = fares.firstNotNullOfOrNull { fare ->
                fare.productName?.trim()?.takeIf { it.isNotEmpty() && !it.startsWith("single ride", ignoreCase = true) }
            }
            return reason?.replaceFirstChar { it.uppercase() } ?: "Free"
        }
        val first = fares.first()
        if (fares.all { it.cents == first.cents }) return "Fare: ${money(first.cents)}"
        return "Fare: " + fares.joinToString(" · ") { "${money(it.cents)} ${it.mediumName ?: it.medium.label}" }
    }
}
