import Foundation

public enum BlendMode: String, CaseIterable, Hashable, Codable, Sendable {
    case normal
    case multiply
    case screen
    case overlay
    case darken
    case lighten
    case colorDodge
    case colorBurn
    case hardLight
    case softLight
    case difference
    case exclusion

    public var displayName: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .colorDodge: return "Color Dodge"
        case .colorBurn: return "Color Burn"
        case .hardLight: return "Hard Light"
        case .softLight: return "Soft Light"
        case .difference: return "Difference"
        case .exclusion: return "Exclusion"
        }
    }

    public var shaderIndex: UInt32 {
        switch self {
        case .normal: return 0
        case .multiply: return 1
        case .screen: return 2
        case .overlay: return 3
        case .darken: return 4
        case .lighten: return 5
        case .colorDodge: return 6
        case .colorBurn: return 7
        case .hardLight: return 8
        case .softLight: return 9
        case .difference: return 10
        case .exclusion: return 11
        }
    }
}
