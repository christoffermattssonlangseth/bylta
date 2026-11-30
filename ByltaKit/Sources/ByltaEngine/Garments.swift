import Foundation

public enum Outerwear: String, Sendable, Codable, CaseIterable, Hashable {
    case winterOverall      // vinteroverall
    case linedRainGear      // fodrade galonbyxor + galonjacka
    case rainGear           // ofodrade galonkläder
    public var isWaterproof: Bool { self != .winterOverall }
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
}

public enum Mittens: String, Sendable, Codable, CaseIterable, Hashable {
    case none
    case linedWaterproof      // fodrade vattentäta vantar
    case woolPlusWaterproof   // ullvantar + skalvantar
}

public enum Boots: String, Sendable, Codable, CaseIterable, Hashable {
    case rubberBoots        // gummistövlar
    case linedRubberBoots   // fodrade gummistövlar
    case winterBoots        // vinterkängor
}

public enum PackItem: String, Sendable, Codable, CaseIterable, Hashable {
    case spareMittens, spareSocks, spareWoolSocks, dryLayer, spareHat
    case otherOuterwear     // "pack the other set"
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
