import Foundation

public enum BlendMode: String, CaseIterable, Hashable, Codable, Sendable {
    case normal
    case multiply
    case screen
    case overlay

    public var shaderIndex: UInt32 {
        switch self {
        case .normal: return 0
        case .multiply: return 1
        case .screen: return 2
        case .overlay: return 3
        }
    }
}
