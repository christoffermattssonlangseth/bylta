package se.bylta.app.ui

import se.bylta.app.data.Settings.t
import se.bylta.engine.Boots
import se.bylta.engine.ChildRecommendation
import se.bylta.engine.DecisionZone
import se.bylta.engine.Hat
import se.bylta.engine.Mittens
import se.bylta.engine.Outerwear
import se.bylta.engine.PackItem
import se.bylta.engine.ReasonFormatter

/** Tap-to-explain texts for one child's recommendation (same wording as the iPhone app). */
class Explainer(private val rec: ChildRecommendation, private val f: ReasonFormatter) {
    /** Wind chill plus raw cold: how it feels for the kids. */
    private val feels get() = f.temp(rec.feelsLikeForKids)
    private fun pct(p: Double) = Look.pct(p)

    val zone: String get() = when (rec.zone) {
        DecisionZone.wet -> t("Blött: regn, snöblandat eller slask under utetiderna, så det blir galonkläder.",
                              "Wet: rain, sleet or slush while they're outside, so rain gear.")
        DecisionZone.winter -> t("Vinter: kallt och torrt hela dagen, så det blir vinteroverall.",
                                 "Winter: cold and dry all day, so the winter overall.")
        DecisionZone.inBetween -> t("Gränsfall runt noll: Bylta väger plaggen mot varandra och packar alltid det andra setet.",
                                    "Borderline around zero: Bylta weighs the outfits against each other and always packs the other set.")
        DecisionZone.mild -> t("Milt: lättare kläder vägs mot varandra. Det andra setet packas bara om vädret kan slå om.",
                               "Mild: lighter clothes are weighed against each other. The other set is packed only if the weather may turn.")
    }

    val wetFromAbove: String get() = if (rec.probabilityWetFromAbove < 0.01)
        t("Ingen nederbörd som blöter väntas under utetiderna.", "No wetting precipitation expected while they're outside.")
    else t("${pct(rec.probabilityWetFromAbove)} risk att bli blöt av regn, blötsnö eller snöblandat under utetiderna. SMHI, Yr och Open-Meteo vägda tillsammans.",
           "${pct(rec.probabilityWetFromAbove)} chance of getting wet from rain, wet snow or sleet while outside. SMHI, Yr and Open-Meteo weighed together.")

    val wetGround: String get() = t(
        "${pct(rec.probabilityWetGround)} risk för blöt eller slaskig mark: från senaste dygnets regn, tö och smältande snö, justerat för hur ofta just ${rec.childName} brukar bli blöt.",
        "${pct(rec.probabilityWetGround)} chance of wet or slushy ground: from the last day's rain, thaw and melting snow, adjusted for how often ${rec.childName} gets wet.")

    /** The ring shows P(the chosen outfit is good enough); the bars show P(strictly best). */
    val decision: String get() {
        val chosen = f.name(rec.outerwear).lowercase()
        val enough = t("${pct(rec.confidence)} chans att $chosen räcker bra idag.", "${pct(rec.confidence)} chance that $chosen is good enough today.")
        val own = rec.scenarioShares[rec.outerwear] ?: 0.0
        val best = rec.scenarioShares.maxByOrNull { it.value }
        if (best != null && best.key != rec.outerwear && best.value > own) {
            return enough + " " + t("${f.name(best.key)} är strikt bäst i ${pct(best.value)} av scenarierna, men $chosen är nästan lika bra då och mycket bättre annars.",
                                    "${f.name(best.key)} is strictly best in ${pct(best.value)} of the scenarios, but $chosen is nearly as good then and much better otherwise.")
        }
        if (rec.confidence >= 0.8) return t("Ett klart val:", "A clear choice:") + " " + enough
        return enough + " " + t("Osäkerheten kommer från prognosen och från hur varmt ${rec.childName} brukar gå.",
                                "The uncertainty comes from the forecast and from how warm ${rec.childName} usually runs.")
    }

    fun backup(alt: Outerwear) = t(
        "${f.name(alt)} är klart bättre i ${pct(rec.backupNeed)} av scenarierna idag. Packa den så att pedagogerna kan byta om vädret slår om.",
        "${f.name(alt)} is clearly better in ${pct(rec.backupNeed)} of today's scenarios. Pack it so the teachers can switch if the weather turns.")

    val base: String get() = if (rec.outerwear == Outerwear.linedRainGear || rec.outerwear == Outerwear.rainGear)
        t("Galon andas inte. Ull närmast kroppen håller värmen även när den blir fuktig.", "Rain gear doesn't breathe. Wool next to the skin stays warm even when damp.")
    else t("Ull värmer även när den blir fuktig. Känns som $feels som kallast.", "Wool stays warm even when damp. Feels like $feels at the coldest.")
    val mid: String get() = t("Ett extra lager för värmen: känns som $feels som kallast under utetiderna.",
                              "An extra layer for warmth: feels like $feels at the coldest while outside.")
    val hat: String get() = when (rec.hat) {
        Hat.sun -> t("Sol och UV-säsong: solhatt.", "Sun and UV season: sun hat.")
        Hat.thick -> t("Kallt eller blåsigt (känns som $feels): tjock mössa.", "Cold or windy (feels like $feels): thick hat.")
        else -> t("Känns som $feels: en tunn mössa räcker.", "Feels like $feels: a thin hat is enough.")
    }
    val mittens: String get() = when (rec.mittens) {
        Mittens.woolPlusWaterproof -> t("Kallt (känns som $feels): ullvantar under skalvantar.", "Cold (feels like $feels): wool mittens under shell mittens.")
        Mittens.thin -> t("Svalt men torrt: tunna vantar räcker.", "Cool but dry: thin gloves are enough.")
        else -> t("Vattentäta och fodrade: vantarna blir blöta först av allt.", "Waterproof and lined: mittens are the first thing to get wet.")
    }
    val boots: String get() = when (rec.boots) {
        Boots.winterBoots -> t("Kallt och torrt eller snö på marken: vinterkängor.", "Cold and dry or snow on the ground: winter boots.")
        Boots.linedRubberBoots -> t("Fodrade stövlar: varma och vattentäta när det är runt noll.", "Lined rubber boots: warm and waterproof around zero.")
        Boots.rubberBoots -> t("Gummistövlar för vattenpölar och blöt mark.", "Rubber boots for puddles and wet ground.")
        Boots.sneakers -> t("Torrt och milt: gympaskor.", "Dry and mild: sneakers.")
        Boots.sandals -> t("Varmt och torrt: sandaler.", "Warm and dry: sandals.")
    }
    fun pack(p: PackItem): String = when (p) {
        PackItem.spareMittens -> t("Vantar blir alltid blöta. Ett extra par gör eftermiddagen varm.", "Mittens always get wet. A spare pair keeps the afternoon warm.")
        PackItem.spareSocks, PackItem.spareWoolSocks -> t("Blöta strumpor är det som fryser först.", "Wet socks are what gets cold first.")
        PackItem.dryLayer -> t("${pct(rec.probabilityWet)} risk att bli blöt idag: ett torrt ombyte.", "${pct(rec.probabilityWet)} chance of getting wet today: a dry change.")
        PackItem.spareHat -> t("En blöt mössa ger ett kallt huvud.", "A wet hat makes a cold head.")
        PackItem.sunscreen -> t("Sol och UV-säsong.", "Sun and UV season.")
        PackItem.waterBottle -> t("Varmt idag: vatten.", "Warm today: water.")
        PackItem.otherOuterwear -> rec.alternative?.let(::backup) ?: ""
    }

    /** Every reason, deduplicated, in the engine's order. */
    val reasons: List<String> get() = (rec.outerwearWhy + rec.layersWhy + rec.packWhy).map(f::text).distinct()
    /** Norwegian outdoor-time guidance, shown up front when the wind chill is −10 °C or colder. */
    val coldLimit: String? get() = rec.outerwearWhy.firstOrNull { it.kind == "coldLimit" }?.let(f::text)
}
