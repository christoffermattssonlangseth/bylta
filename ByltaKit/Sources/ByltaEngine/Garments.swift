import Foundation

public enum Outerwear: String, Sendable, Codable, CaseIterable, Hashable {
    case winterOverall      // vinteroverall
    case linedRainGear      // fodrade galonbyxor + galonjacka
    case rainGear           // ofodrade galonkläder
    case softshell          // skaljacka + skalbyxor (spring/autumn, dry)
    case lightJacket        // tunn jacka (late spring, early autumn)
    case noJacket           // summer: just clothes

    public var isWaterproof: Bool { self == .linedRainGear || self == .rainGear }

    /// How much of a soaking gets through: 1 = all of it, 0 = none.
    var wetExposure: Double {
        switch self {
        case .winterOverall: 1
        case .linedRainGear, .rainGear: 0
        case .softshell: 0.45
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
    public static func < (a: Self, b: Self) -> Bool { a.order < b.order }
    var order: Int { switch self { case .none: 0; case .fleece: 1; case .thickWool: 2 } }
    var warmer: MidLayer { switch self { case .none: .fleece; case .fleece, .thickWool: .thickWool } }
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
