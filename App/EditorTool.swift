import Foundation

enum EditorTool: String, CaseIterable, Identifiable, Sendable {
    case move
    case freeTransform
    case hand
    case zoom
    case selectRect
    case selectEllipse
    case lasso
    case polygonLasso
    case magicWand
    case crop
    case brush
    case eraser
    case fill
    case eyedropper

    var id: String { rawValue }

    var title: String {
        switch self {
        case .move: return "Move"
        case .freeTransform: return "Free Transform"
        case .hand: return "Hand"
        case .zoom: return "Zoom"
        case .selectRect: return "Rectangle Select"
        case .selectEllipse: return "Ellipse Select"
        case .lasso: return "Lasso"
        case .polygonLasso: return "Polygon Lasso"
        case .magicWand: return "Magic Wand"
        case .crop: return "Crop"
        case .brush: return "Brush"
        case .eraser: return "Eraser"
        case .fill: return "Flood Fill"
        case .eyedropper: return "Eyedropper"
        }
    }

    var symbolName: String {
        switch self {
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .freeTransform: return "arrow.up.left.and.arrow.down.right"
        case .hand: return "hand.raised"
        case .zoom: return "magnifyingglass"
        case .selectRect: return "rectangle.dashed"
        case .selectEllipse: return "circle.dashed"
        case .lasso: return "lasso"
        case .polygonLasso: return "pentagon"
        case .magicWand: return "wand.and.stars"
        case .crop: return "crop"
        case .brush: return "paintbrush.pointed"
        case .eraser: return "eraser"
        case .fill: return "drop.fill"
        case .eyedropper: return "eyedropper"
        }
    }

    var shortcutKey: String {
        switch self {
        case .move: return "V"
        case .freeTransform: return "T"
        case .hand: return "H"
        case .zoom: return "Z"
        case .selectRect: return "M"
        case .selectEllipse: return "O"
        case .lasso: return "L"
        case .polygonLasso: return "P"
        case .magicWand: return "W"
        case .crop: return "C"
        case .brush: return "B"
        case .eraser: return "E"
        case .fill: return "F"
        case .eyedropper: return "I"
        }
    }

    var hint: String {
        switch self {
        case .move: return "Drag to move active layer"
        case .freeTransform: return "Drag corners to scale, top handle to rotate, Return to apply, Esc to cancel"
        case .hand: return "Drag to pan canvas (or hold Space)"
        case .zoom: return "Click to zoom in, Option-click to zoom out"
        case .selectRect: return "Drag to select rectangle"
        case .selectEllipse: return "Drag to select ellipse"
        case .lasso: return "Drag freehand to select region"
        case .polygonLasso: return "Click vertices, double-click or Return to close"
        case .magicWand: return "Click to select similar colours"
        case .crop: return "Drag region to crop canvas"
        case .brush: return "Left-drag: foreground, Right-drag: background, [ ] size"
        case .eraser: return "Drag to erase on active layer, [ ] size"
        case .fill: return "Left-click: fill foreground, Right-click: fill background"
        case .eyedropper: return "Left-click: pick foreground, Right-click: pick background"
        }
    }

    static func fromKey(_ char: String) -> EditorTool? {
        let upper = char.uppercased()
        return allCases.first { $0.shortcutKey == upper }
    }
}
