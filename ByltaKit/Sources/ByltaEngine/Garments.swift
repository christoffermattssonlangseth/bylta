import Foundation

public enum Outerwear: String, Sendable, Codable, CaseIterable, Hashable {
    case winterOverall      // vinteroverall
    /// Vinteroverall + galonbyxor över: Norwegian preschools' answer to wet snow and slush (Babyverden; kindergarten
    /// lists): as warm as the overall, and the rain trousers keep the seat and knees dry. Owned when both are.
    case overallRainPants
    /// Mellansäsongsoverall: lightly padded (Reima's midseason line). Opt-in.
    case midseasonOverall
    case linedRainGear      // fodrade galonbyxor + galonjacka
    case rainGear           // ofodrade galonkläder
    /// Skalkläder: unlined, breathable shell jacket + trousers. Its warmth comes from the middle layer underneath
    /// (the stored name is kept for compatibility).
    case softshell
    case lightJacket        // tunn jacka (late spring, early autumn)
    case noJacket           // summer: just clothes

    public var isWaterproof: Bool { self == .linedRainGear || self == .rainGear }

    /// How much of a soaking gets through: 1 = all of it, 0 = none.
    var wetExposure: Double {
        switch self {
        case .winterOverall, .midseasonOverall: 1
        case .overallRainPants: 0.4
        case .linedRainGear, .rainGear: 0
        case .softshell: 0.15   // taped seams, but children sit in slush
        case .lightJacket: 0.9
        case .noJacket: 0.8
        }
    }
}

public enum BaseLayer: String, Sendable, Codable, CaseIterable, Hashable {
    case none, wool
}

public enum MidLayer: String, Sendable, Codable, CaseIterable, Hashable, Comparable {
    case none, fleece, thickWool
    /// Down vest or insulated mid jacket, for shell clothing in the cold.
    case insulated
    public static func < (a: Self, b: Self) -> Bool { a.order < b.order }
    var order: Int { switch self { case .none: 0; case .fleece: 1; case .thickWool: 2; case .insulated: 3 } }
    var warmer: MidLayer { switch self { case .none: .fleece; case .fleece, .thickWool: .thickWool; case .insulated: .insulated } }
}

public enum Hat: String, Sendable, Codable, CaseIterable, Hashable {
    case none, thin, thick
    case sun                // solhatt/keps
}

public enum Mittens: String, Sendable, Codable, CaseIterable, Hashable {
    case none
    case thin                 // tunna vantar/fingervantar
    case linedWaterproof      // fodrade vattentäta vantar
    case woolPlusWaterproof   // ullvantar + skalvantar
}

public enum Boots: String, Sendable, Codable, CaseIterable, Hashable {
    case rubberBoots        // gummistövlar
    case linedRubberBoots   // fodrade gummistövlar
    case winterBoots        // vinterkängor
    case sneakers           // gympaskor
    case sandals            // sandaler
}

public enum PackItem: String, Sendable, Codable, CaseIterable, Hashable {
    case spareMittens, spareSocks, spareWoolSocks, dryLayer, spareHat
    case otherOuterwear     // "pack the other set"
    case sunscreen, waterBottle
}

/// Anything a child can own. Used to filter suggestions to what the family has.
public enum Garment: Hashable, Sendable, Codable {
    case outerwear(Outerwear)
    case mid(MidLayer)
    case hat(Hat)
    case mittens(Mittens)
    case boots(Boots)
    case woolBase
}

extension Garment {
    /// Every garment the app knows, for "the family owns everything except …".
    public static var all: Set<Garment> {
        var s = Set<Garment>()
        Outerwear.allCases.forEach { s.insert(.outerwear($0)) }
        MidLayer.allCases.filter { $0 != .none }.forEach { s.insert(.mid($0)) }
        Hat.allCases.filter { $0 != .none }.forEach { s.insert(.hat($0)) }
        Mittens.allCases.filter { $0 != .none }.forEach { s.insert(.mittens($0)) }
        Boots.allCases.forEach { s.insert(.boots($0)) }
        s.insert(.woolBase)
        return s
    }

    /// What a family is assumed to own until they say otherwise: everything except shell clothing and an
    /// insulated middle layer, which are less common in preschool wardrobes and must be switched on.
    public static var defaultOwned: Set<Garment> {
        all.subtracting([.outerwear(.softshell), .outerwear(.midseasonOverall), .mid(.insulated)])
    }
}
