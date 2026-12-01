import Foundation

/// Turns engine output into human text. Kept in the engine (pure Swift) so the
/// "why" strings are unit-testable. The app's own UI chrome uses a String Catalog.
public struct ReasonFormatter: Sendable {
    public enum Language: String, Sendable, CaseIterable { case sv, en }
    public var language: Language
    public init(language: Language = .sv) { self.language = language }

    private func t(_ sv: String, _ en: String) -> String { language == .sv ? sv : en }

    public func temp(_ c: Double) -> String {
        let r = (c * 10).rounded() / 10
        let v = abs(r) < 0.05 ? 0 : r
        let s = v == v.rounded() ? String(format: "%.0f", abs(v)) : String(format: "%.1f", abs(v))
        let num = language == .sv ? s.replacingOccurrences(of: ".", with: ",") : s
        return (v > 0 ? "+" : v < 0 ? "−" : "") + num + " °C"
    }
    func mm(_ x: Double) -> String {
        let s = String(format: x < 10 ? "%.1f" : "%.0f", x)
        return (language == .sv ? s.replacingOccurrences(of: ".", with: ",") : s) + " mm"
    }
    func pct(_ p: Double) -> String { "\(Int((p * 100).rounded())) %" }

    public func window(_ w: OutdoorWindow) -> String {
        w.isMorning ? t("på förmiddagen", "in the morning") : t("efter lunch", "after lunch")
    }

    public func name(_ o: Outerwear) -> String {
        switch o {
        case .winterOverall: t("Vinteroverall", "Winter overall")
        case .overallRainPants: t("Overall + galonbyxor", "Overall + rain trousers")
        case .midseasonOverall: t("Mellansäsongsoverall", "Midseason overall")
        case .linedRainGear: t("Fodrade galonkläder", "Lined rain gear")
        case .rainGear: t("Galonkläder", "Rain gear")
        case .softshell: t("Skalkläder", "Shell jacket + trousers")
        case .lightJacket: t("Tunn jacka", "Light jacket")
        case .noJacket: t("Ingen jacka", "No jacket")
        }
    }
    public func name(_ b: BaseLayer) -> String? {
        b == .wool ? t("Underställ i ull", "Wool base layer") : nil
    }
    public func name(_ m: MidLayer) -> String? {
        switch m {
        case .none: nil
        case .fleece: t("Fleece", "Fleece")
        case .thickWool: t("Tjock ylletröja", "Thick wool sweater")
        case .insulated: t("Dunväst eller fodrad mellanjacka", "Down vest or insulated mid-layer")
        }
    }
    public func name(_ h: Hat) -> String? {
        switch h {
        case .none: nil
        case .thin: t("Tunn mössa", "Thin hat")
        case .thick: t("Tjock mössa", "Thick hat")
        case .sun: t("Solhatt", "Sun hat")
        }
    }
    public func name(_ m: Mittens) -> String? {
        switch m {
        case .none: nil
        case .thin: t("Tunna vantar", "Thin gloves")
        case .linedWaterproof: t("Fodrade vattentäta vantar", "Lined waterproof mittens")
        case .woolPlusWaterproof: t("Ullvantar + skalvantar", "Wool mittens + waterproof shells")
        }
    }
    public func name(_ b: Boots) -> String {
        switch b {
        case .rubberBoots: t("Gummistövlar", "Rubber boots")
        case .linedRubberBoots: t("Fodrade gummistövlar", "Lined rubber boots")
        case .winterBoots: t("Vinterkängor", "Winter boots")
        case .sneakers: t("Gympaskor", "Trainers")
        case .sandals: t("Sandaler", "Sandals")
        }
    }
    public func name(_ p: PackItem, other: Outerwear? = nil) -> String {
        switch p {
        case .spareMittens: t("Extra vantar", "Spare mittens")
        case .spareSocks: t("Extra strumpor", "Spare socks")
        case .spareWoolSocks: t("Extra ullstrumpor", "Spare wool socks")
        case .dryLayer: t("Torrt ombyte (underställ + byxor)", "Dry change (base layer + trousers)")
        case .spareHat: t("Extra mössa", "Spare hat")
        case .sunscreen: t("Solkräm", "Sunscreen")
        case .waterBottle: t("Vattenflaska", "Water bottle")
        case .otherOuterwear: other.map { t("Packa även: \(name($0).lowercased())", "Also pack: \(name($0).lowercased())") } ?? t("Det andra setet", "The other set")
        }
    }
    public func name(_ g: Garment) -> String {
        switch g {
        case .outerwear(let o): name(o)
        case .mid(let m): name(m) ?? "–"
        case .hat(let h): name(h) ?? "–"
        case .mittens(let m): name(m) ?? "–"
        case .boots(let b): name(b)
        case .woolBase: name(BaseLayer.wool)!
        }
    }
    public func name(_ g: GroundState) -> String {
        switch g {
        case .frozenOrDry: t("frusen/torr mark", "frozen/dry ground")
        case .snowCovered: t("snötäckt mark", "snow-covered ground")
        case .slushyWet: t("slask och blöt mark", "slush and wet ground")
        case .muddy: t("lerigt", "mud")
        }
    }
    func name(_ p: PrecipitationType) -> String {
        switch p {
        case .rain, .unknown, .none: t("regn", "rain")
        case .drizzle: t("duggregn", "drizzle")
        case .freezingRain, .freezingDrizzle: t("underkylt regn", "freezing rain")
        case .snow, .graupel, .icePellets, .hail: t("snö", "snow")
        case .wetSnow: t("blötsnö", "wet snow")
        case .rainSnowMix: t("snöblandat regn", "sleet")
        }
    }
    public func name(_ a: FeedbackAnswer) -> String {
        switch a {
        case .tooCold: t("För kallt", "Too cold")
        case .justRight: t("Lagom", "Just right")
        case .tooWarm: t("För varmt", "Too warm")
        case .gotWet: t("Blev blöt", "Got wet")
        }
    }
    public func name(_ s: FeedbackSource) -> String {
        switch s {
        case .parent: t("Förälder", "Parent")
        case .teacher: t("Pedagog", "Teacher")
        case .child: t("Barnet", "Child")
        }
    }

    public func text(_ r: Reason) -> String {
        switch r {
        case let .wetFromAbove(w, p, mm, type):
            return t("\(pct(p)) risk att bli blöt \(window(w)): \(name(type)), \(self.mm(mm)).",
                     "\(pct(p)) chance of getting wet \(window(w)): \(name(type)), \(self.mm(mm)).")
        case let .wetSnow(temp, wb):
            return t("Blötsnö: \(self.temp(temp)) i luften, våttemperatur \(self.temp(wb)). Den smälter på kläderna.",
                     "Wet snow: \(self.temp(temp)) air, wet-bulb \(self.temp(wb)). It melts into clothes.")
        case let .wetGround(w, state, maxT, rain, snow):
            var cause: [String] = []
            if rain >= 0.5 { cause.append(t("\(mm(rain)) regn senaste dygnet", "\(mm(rain)) of rain in the last 24 h")) }
            if snow >= 0.5 { cause.append(t("\(mm(snow)) snö som smälter", "\(mm(snow)) of melting snow")) }
            let because = cause.isEmpty ? "" : ": " + cause.joined(separator: t(" och ", " and "))
            return t("Räkna med \(name(state)) \(window(w)) (\(temp(maxT)))\(because).",
                     "Expect \(name(state)) \(window(w)) (\(temp(maxT)))\(because).")
        case let .thaw(from, to):
            return t("Kall morgon (\(temp(from))) men tö efter lunch (\(temp(to))).",
                     "Cold morning (\(temp(from))) but thawing after lunch (\(temp(to))).")
        case let .frozenGround(maxT):
            return t("Marken är frusen och torr: högst \(temp(maxT)).", "The ground stays frozen and dry: at most \(temp(maxT)).")
        case .snowOnGround:
            return t("Snö på marken, så det blir sittande i snön.", "Snow on the ground, so expect sitting in it.")
        case .icy:
            return t("Gårdagens blöta har frusit, så det kan vara halt.", "Yesterday's wet has frozen, so it may be icy.")
        case let .coldAndDry(maxT):
            return t("Kallt och torrt hela dagen (högst \(temp(maxT))).", "Cold and dry all day (at most \(temp(maxT))).")
        case let .windChill(air, feels):
            return t("Blåsigt: \(temp(air)) känns som \(temp(feels)) i barnhöjd.",
                     "Windy: \(temp(air)) feels like \(temp(feels)) at child height.")
        case let .tooWarmForOverall(temp):
            return t("Varmt för overall (\(self.temp(temp))): öppna dragkedjan vid behov.",
                     "Warm for an overall (\(self.temp(temp))): open the zip if needed.")
        case let .uncertain(conf, alt):
            return t("Gränsfall: \(pct(conf)) säkert. \(name(alt)) är alternativet.",
                     "Borderline: \(pct(conf)) sure. \(name(alt)) is the alternative.")
        case let .changeAtLunch(from, to):
            return t("Byt från \(name(from).lowercased()) till \(name(to).lowercased()) efter lunch.",
                     "Change from \(name(from).lowercased()) to \(name(to).lowercased()) after lunch.")
        case let .notOwned(wanted, using):
            if let using {
                return t("Saknar \(name(wanted).lowercased()), så det blir \(name(using).lowercased()).",
                         "No \(name(wanted).lowercased()), so using \(name(using).lowercased()).")
            }
            return t("Saknar \(name(wanted).lowercased()).", "Missing \(name(wanted).lowercased()).")
        case let .childOffset(o):
            return o > 0
                ? t("Går varmt (\(temp(o)) justering).", "Runs warm (\(temp(o)) adjustment).")
                : t("Fryser lätt (\(temp(o)) justering).", "Runs cold (\(temp(o)) adjustment).")
        case .woolUnderRainGear:
            return t("Galon andas inte, så ull närmast kroppen håller värmen även fuktig.",
                     "Rain gear doesn't breathe; wool stays warm even when damp.")
        case let .cold(feels):
            return t("Känns som \(temp(feels)) som kallast.", "Feels like \(temp(feels)) at the coldest.")
        case let .packOther(o):
            return t("Packa \(name(o).lowercased()) som reserv ifall vädret slår om.",
                     "Pack the \(name(o).lowercased()) in case the weather turns.")
        case let .dryLayer(p):
            return t("\(pct(p)) risk att bli blöt, så packa torrt ombyte.", "\(pct(p)) chance of getting wet, so pack a dry change.")
        case .spareMittens:
            return t("Vantar blir alltid blöta.", "Mittens always get wet.")
        case let .mild(maxT):
            return t("Milt och torrt (\(temp(maxT))), så lättare kläder räcker.", "Mild and dry (\(temp(maxT))), so lighter clothes will do.")
        case let .warmRain(temp):
            return t("Varmt regn (\(self.temp(temp))): att bli blöt gör inget, men galonkläderna ligger i väskan.",
                     "Warm rain (\(self.temp(temp))): getting wet is fine, and the rain gear is in the bag.")
        case let .rawCold(temp, rh, by):
            return t("Rått: \(self.temp(temp)), \(Int(rh.rounded())) % luftfuktighet och mulet. Känns ungefär \(String(format: "%.1f", by).replacingOccurrences(of: ".", with: ",")) °C kallare än termometern.",
                     "Raw: \(self.temp(temp)), \(Int(rh.rounded())) % humidity and overcast. Feels about \(String(format: "%.1f", by)) °C colder than the thermometer.")
        case let .coldLimit(e, advice):
            switch advice {
            case .watch:
                return t("\(temp(e)) med vinden: håll koll på kinder, näsa och fingrar och gå in och värm er vid behov. Norska Helsenorge: −10 till −15 kräver extra uppmärksamhet.",
                         "\(temp(e)) with the wind: watch cheeks, nose and fingers and warm up indoors when needed. Norway's Helsenorge: −10 to −15 calls for extra attention.")
            case .indoorsUnder3:
                return t("\(temp(e)) med vinden: norska riktlinjer (Bergen kommun) säger att barn under 3 år inte bör vara ute vid −10 eller kallare.",
                         "\(temp(e)) with the wind: Norwegian guidance (Bergen) says children under 3 should not be outdoors at −10 or colder.")
            case .shortOutings:
                return t("\(temp(e)) med vinden: bara korta stunder ute, även för större barn (norska riktlinjer: ner till −15 i kortare perioder). Buffen får inte täcka munnen.",
                         "\(temp(e)) with the wind: short spells outdoors only, even for older children (Norwegian guidance: down to −15 for shorter periods). Keep the buff off the mouth.")
            }
        case let .drizzleInOverall(rate, leak):
            let r = String(format: "%.1f", rate)
            return t("Bara duggregn (\(r.replacingOccurrences(of: ".", with: ",")) mm/h): overallen håller ute det mesta, ungefär \(pct(leak)) tränger igenom. Sitter de i blöta sandlådan blir de ändå blöta.",
                     "Only drizzle (\(r) mm/h): the overall keeps most of it out, about \(pct(leak)) gets through. Sitting in a wet sandpit still soaks it.")
        case let .sun(maxT):
            return t("Sol och \(temp(maxT)): solhatt och solkräm.", "Sunny and \(temp(maxT)): sun hat and sunscreen.")
        case .noRecentObservations:
            return t("Inga observationer från senaste dygnet; markläget är osäkert.",
                     "No observations from the last 24 h; ground state is uncertain.")
        }
    }
}
