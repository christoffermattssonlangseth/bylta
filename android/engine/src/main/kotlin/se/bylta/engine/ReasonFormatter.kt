package se.bylta.engine

import kotlin.math.abs

enum class Language { sv, en; val raw: String get() = name }

/** Turns engine output into human text (Swedish or English). Mirrors ByltaKit's ReasonFormatter exactly. */
class ReasonFormatter(val language: Language = Language.sv) {

    private fun t(sv: String, en: String) = if (language == Language.sv) sv else en

    fun temp(c: Double): String {
        val r = (c * 10).swiftRounded() / 10
        val v = if (abs(r) < 0.05) 0.0 else r
        val s = if (v == v.swiftRounded()) cFormat(abs(v), 0) else cFormat(abs(v), 1)
        val num = if (language == Language.sv) s.replace(".", ",") else s
        return (if (v > 0) "+" else if (v < 0) "−" else "") + num + " °C"
    }

    fun mm(x: Double): String {
        val s = cFormat(x, if (x < 10) 1 else 0)
        return (if (language == Language.sv) s.replace(".", ",") else s) + " mm"
    }

    fun pct(p: Double): String = "${(p * 100).swiftRounded().toInt()} %"

    fun window(w: OutdoorWindow): String = if (w.isMorning) t("på förmiddagen", "in the morning") else t("efter lunch", "after lunch")

    fun name(o: Outerwear): String = when (o) {
        Outerwear.winterOverall -> t("Vinteroverall", "Winter overall")
        Outerwear.overallRainPants -> t("Overall + galonbyxor", "Overall + rain trousers")
        Outerwear.midseasonOverall -> t("Mellansäsongsoverall", "Midseason overall")
        Outerwear.linedRainGear -> t("Fodrade galonkläder", "Lined rain gear")
        Outerwear.rainGear -> t("Galonkläder", "Rain gear")
        Outerwear.softshell -> t("Skalkläder", "Shell jacket + trousers")
        Outerwear.lightJacket -> t("Tunn jacka", "Light jacket")
        Outerwear.noJacket -> t("Ingen jacka", "No jacket")
    }

    fun name(b: BaseLayer): String? = if (b == BaseLayer.wool) t("Underställ i ull", "Wool base layer") else null

    fun name(m: MidLayer): String? = when (m) {
        MidLayer.none -> null
        MidLayer.fleece -> t("Fleece", "Fleece")
        MidLayer.thickWool -> t("Tjock ylletröja", "Thick wool sweater")
        MidLayer.insulated -> t("Dunväst eller fodrad mellanjacka", "Down vest or insulated mid-layer")
    }

    fun name(h: Hat): String? = when (h) {
        Hat.none -> null
        Hat.thin -> t("Tunn mössa", "Thin hat")
        Hat.thick -> t("Tjock mössa", "Thick hat")
        Hat.sun -> t("Solhatt", "Sun hat")
    }

    fun name(m: Mittens): String? = when (m) {
        Mittens.none -> null
        Mittens.thin -> t("Tunna vantar", "Thin gloves")
        Mittens.linedWaterproof -> t("Fodrade vattentäta vantar", "Lined waterproof mittens")
        Mittens.woolPlusWaterproof -> t("Ullvantar + skalvantar", "Wool mittens + waterproof shells")
    }

    fun name(b: Boots): String = when (b) {
        Boots.rubberBoots -> t("Gummistövlar", "Rubber boots")
        Boots.linedRubberBoots -> t("Fodrade gummistövlar", "Lined rubber boots")
        Boots.winterBoots -> t("Vinterkängor", "Winter boots")
        Boots.sneakers -> t("Gympaskor", "Trainers")
        Boots.sandals -> t("Sandaler", "Sandals")
    }

    fun name(p: PackItem, other: Outerwear? = null): String = when (p) {
        PackItem.spareMittens -> t("Extra vantar", "Spare mittens")
        PackItem.spareSocks -> t("Extra strumpor", "Spare socks")
        PackItem.spareWoolSocks -> t("Extra ullstrumpor", "Spare wool socks")
        PackItem.dryLayer -> t("Torrt ombyte (underställ + byxor)", "Dry change (base layer + trousers)")
        PackItem.spareHat -> t("Extra mössa", "Spare hat")
        PackItem.sunscreen -> t("Solkräm", "Sunscreen")
        PackItem.waterBottle -> t("Vattenflaska", "Water bottle")
        PackItem.otherOuterwear -> other?.let { t("Packa även: ${name(it).lowercase()}", "Also pack: ${name(it).lowercase()}") }
            ?: t("Det andra setet", "The other set")
    }

    fun name(g: Garment): String = when (g) {
        is Garment.Outer -> name(g.value)
        is Garment.Mid -> name(g.value) ?: "–"
        is Garment.HatG -> name(g.value) ?: "–"
        is Garment.MittensG -> name(g.value) ?: "–"
        is Garment.BootsG -> name(g.value)
        Garment.WoolBase -> name(BaseLayer.wool)!!
    }

    fun name(g: GroundState): String = when (g) {
        GroundState.frozenOrDry -> t("frusen/torr mark", "frozen/dry ground")
        GroundState.snowCovered -> t("snötäckt mark", "snow-covered ground")
        GroundState.slushyWet -> t("slask och blöt mark", "slush and wet ground")
        GroundState.muddy -> t("lerigt", "mud")
    }

    fun name(p: PrecipitationType): String = when (p) {
        PrecipitationType.rain, PrecipitationType.unknown, PrecipitationType.none -> t("regn", "rain")
        PrecipitationType.drizzle -> t("duggregn", "drizzle")
        PrecipitationType.freezingRain, PrecipitationType.freezingDrizzle -> t("underkylt regn", "freezing rain")
        PrecipitationType.snow, PrecipitationType.graupel, PrecipitationType.icePellets, PrecipitationType.hail -> t("snö", "snow")
        PrecipitationType.wetSnow -> t("blötsnö", "wet snow")
        PrecipitationType.rainSnowMix -> t("snöblandat regn", "sleet")
    }

    fun name(a: FeedbackAnswer): String = when (a) {
        FeedbackAnswer.tooCold -> t("För kallt", "Too cold")
        FeedbackAnswer.justRight -> t("Lagom", "Just right")
        FeedbackAnswer.tooWarm -> t("För varmt", "Too warm")
        FeedbackAnswer.gotWet -> t("Blev blöt", "Got wet")
    }

    fun name(s: FeedbackSource): String = when (s) {
        FeedbackSource.parent -> t("Förälder", "Parent")
        FeedbackSource.teacher -> t("Pedagog", "Teacher")
        FeedbackSource.child -> t("Barnet", "Child")
    }

    fun text(r: Reason): String = when (r) {
        is Reason.WetFromAbove -> t(
            "${pct(r.probability)} risk att bli blöt ${window(r.window)}: ${name(r.type)}, ${mm(r.millimetres)}.",
            "${pct(r.probability)} chance of getting wet ${window(r.window)}: ${name(r.type)}, ${mm(r.millimetres)}.",
        )
        is Reason.WetSnow -> t(
            "Blötsnö: ${temp(r.temperature)} i luften, våttemperatur ${temp(r.wetBulb)}. Den smälter på kläderna.",
            "Wet snow: ${temp(r.temperature)} air, wet-bulb ${temp(r.wetBulb)}. It melts into clothes.",
        )
        is Reason.WetGround -> {
            val cause = ArrayList<String>()
            if (r.recentRainMM >= 0.5) cause.add(t("${mm(r.recentRainMM)} regn senaste dygnet", "${mm(r.recentRainMM)} of rain in the last 24 h"))
            if (r.recentSnowMM >= 0.5) cause.add(t("${mm(r.recentSnowMM)} snö som smälter", "${mm(r.recentSnowMM)} of melting snow"))
            val because = if (cause.isEmpty()) "" else ": " + cause.joinToString(t(" och ", " and "))
            t(
                "Räkna med ${name(r.state)} ${window(r.window)} (${temp(r.maxTemperature)})$because.",
                "Expect ${name(r.state)} ${window(r.window)} (${temp(r.maxTemperature)})$because.",
            )
        }
        is Reason.Thaw -> t(
            "Kall morgon (${temp(r.from)}) men tö efter lunch (${temp(r.to)}).",
            "Cold morning (${temp(r.from)}) but thawing after lunch (${temp(r.to)}).",
        )
        is Reason.FrozenGround -> t(
            "Marken är frusen och torr: högst ${temp(r.maxTemperature)}.",
            "The ground stays frozen and dry: at most ${temp(r.maxTemperature)}.",
        )
        Reason.SnowOnGround -> t("Snö på marken, så det blir sittande i snön.", "Snow on the ground, so expect sitting in it.")
        Reason.Icy -> t("Gårdagens blöta har frusit, så det kan vara halt.", "Yesterday's wet has frozen, so it may be icy.")
        is Reason.ColdAndDry -> t(
            "Kallt och torrt hela dagen (högst ${temp(r.maxTemperature)}).",
            "Cold and dry all day (at most ${temp(r.maxTemperature)}).",
        )
        is Reason.WindChill -> t(
            "Blåsigt: ${temp(r.air)} känns som ${temp(r.feelsLike)} i barnhöjd.",
            "Windy: ${temp(r.air)} feels like ${temp(r.feelsLike)} at child height.",
        )
        is Reason.TooWarmForOverall -> t(
            "Varmt för overall (${temp(r.temperature)}): öppna dragkedjan vid behov.",
            "Warm for an overall (${temp(r.temperature)}): open the zip if needed.",
        )
        is Reason.Uncertain -> t(
            "Gränsfall: ${pct(r.confidence)} säkert. ${name(r.alternative)} är alternativet.",
            "Borderline: ${pct(r.confidence)} sure. ${name(r.alternative)} is the alternative.",
        )
        is Reason.ChangeAtLunch -> t(
            "Byt från ${name(r.from).lowercase()} till ${name(r.to).lowercase()} efter lunch.",
            "Change from ${name(r.from).lowercase()} to ${name(r.to).lowercase()} after lunch.",
        )
        is Reason.NotOwned -> if (r.using != null) t(
            "Saknar ${name(r.wanted).lowercase()}, så det blir ${name(r.using).lowercase()}.",
            "No ${name(r.wanted).lowercase()}, so using ${name(r.using).lowercase()}.",
        ) else t("Saknar ${name(r.wanted).lowercase()}.", "Missing ${name(r.wanted).lowercase()}.")
        is Reason.ChildOffset -> if (r.offset > 0) t(
            "Går varmt (${temp(r.offset)} justering).", "Runs warm (${temp(r.offset)} adjustment).",
        ) else t("Fryser lätt (${temp(r.offset)} justering).", "Runs cold (${temp(r.offset)} adjustment).")
        Reason.WoolUnderRainGear -> t(
            "Galon andas inte, så ull närmast kroppen håller värmen även fuktig.",
            "Rain gear doesn't breathe; wool stays warm even when damp.",
        )
        is Reason.Cold -> t("Känns som ${temp(r.feelsLike)} som kallast.", "Feels like ${temp(r.feelsLike)} at the coldest.")
        is Reason.PackOther -> t(
            "Packa ${name(r.outerwear).lowercase()} som reserv ifall vädret slår om.",
            "Pack the ${name(r.outerwear).lowercase()} in case the weather turns.",
        )
        is Reason.DryLayer -> t(
            "${pct(r.probability)} risk att bli blöt, så packa torrt ombyte.",
            "${pct(r.probability)} chance of getting wet, so pack a dry change.",
        )
        Reason.SpareMittens -> t("Vantar blir alltid blöta.", "Mittens always get wet.")
        is Reason.Mild -> t(
            "Milt och torrt (${temp(r.maxTemperature)}), så lättare kläder räcker.",
            "Mild and dry (${temp(r.maxTemperature)}), so lighter clothes will do.",
        )
        is Reason.WarmRain -> t(
            "Varmt regn (${temp(r.temperature)}): att bli blöt gör inget, men galonkläderna ligger i väskan.",
            "Warm rain (${temp(r.temperature)}): getting wet is fine, and the rain gear is in the bag.",
        )
        is Reason.RawCold -> {
            val rh = r.humidity.swiftRounded().toInt()
            val by = cFormat(r.feelsColderBy, 1)
            t(
                "Rått: ${temp(r.temperature)}, $rh % luftfuktighet och mulet. Känns ungefär ${by.replace(".", ",")} °C kallare än termometern.",
                "Raw: ${temp(r.temperature)}, $rh % humidity and overcast. Feels about $by °C colder than the thermometer.",
            )
        }
        is Reason.ColdLimit -> when (r.advice) {
            ColdAdvice.watch -> t(
                "${temp(r.effective)} med vinden: håll koll på kinder, näsa och fingrar och gå in och värm er vid behov. Norska Helsenorge: −10 till −15 kräver extra uppmärksamhet.",
                "${temp(r.effective)} with the wind: watch cheeks, nose and fingers and warm up indoors when needed. Norway's Helsenorge: −10 to −15 calls for extra attention.",
            )
            ColdAdvice.indoorsUnder3 -> t(
                "${temp(r.effective)} med vinden: norska riktlinjer (Bergen kommun) säger att barn under 3 år inte bör vara ute vid −10 eller kallare.",
                "${temp(r.effective)} with the wind: Norwegian guidance (Bergen) says children under 3 should not be outdoors at −10 or colder.",
            )
            ColdAdvice.shortOutings -> t(
                "${temp(r.effective)} med vinden: bara korta stunder ute, även för större barn (norska riktlinjer: ner till −15 i kortare perioder). Buffen får inte täcka munnen.",
                "${temp(r.effective)} with the wind: short spells outdoors only, even for older children (Norwegian guidance: down to −15 for shorter periods). Keep the buff off the mouth.",
            )
        }
        is Reason.DrizzleInOverall -> {
            val rate = cFormat(r.mmPerHour, 1)
            t(
                "Bara duggregn (${rate.replace(".", ",")} mm/h): overallen håller ute det mesta, ungefär ${pct(r.leak)} tränger igenom. Sitter de i blöta sandlådan blir de ändå blöta.",
                "Only drizzle ($rate mm/h): the overall keeps most of it out, about ${pct(r.leak)} gets through. Sitting in a wet sandpit still soaks it.",
            )
        }
        is Reason.Sun -> t("Sol och ${temp(r.temperature)}: solhatt och solkräm.", "Sunny and ${temp(r.temperature)}: sun hat and sunscreen.")
        Reason.NoRecentObservations -> t(
            "Inga observationer från senaste dygnet; markläget är osäkert.",
            "No observations from the last 24 h; ground state is uncertain.",
        )
    }
}
