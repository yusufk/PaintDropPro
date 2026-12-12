import Foundation

public enum SelectionCombineMode: String, CaseIterable, Hashable, Codable, Sendable {
    case replace
    case add
    case subtract

    public var displayName: String {
        switch self {
        case .replace: return "Replace"
        case .add: return "Add"
        case .subtract: return "Subtract"
        }
    }
}

public struct IntRect: Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }
}

/// Compact 8-bit selection mask (0 = unselected, 255 = fully selected) in document pixel coordinates.
public struct SelectionMask: Hashable, Sendable {
    public let size: PixelSize
    public var alpha: [UInt8]

    public init(size: PixelSize, filled: UInt8 = 0) {
        self.size = size
        self.alpha = [UInt8](repeating: filled, count: size.width * size.height)
    }

    public var isEmpty: Bool {
        !alpha.contains { $0 > 0 }
    }

    public func value(x: Int, y: Int) -> UInt8 {
        guard x >= 0, x < size.width, y >= 0, y < size.height else { return 0 }
        return alpha[y * size.width + x]
    }

    public mutating func setValue(_ v: UInt8, x: Int, y: Int) {
        guard x >= 0, x < size.width, y >= 0, y < size.height else { return }
        alpha[y * size.width + x] = v
    }

    public mutating func clear() {
        for i in alpha.indices { alpha[i] = 0 }
    }

    public mutating func selectAll() {
        for i in alpha.indices { alpha[i] = 255 }
    }

    public mutating func invert() {
        for i in alpha.indices { alpha[i] = 255 &- alpha[i] }
    }

    public mutating func applyMask(_ incoming: [UInt8], mode: SelectionCombineMode) {
        precondition(incoming.count == alpha.count)
        switch mode {
        case .replace:
            alpha = incoming
        case .add:
            for i in alpha.indices {
                alpha[i] = max(alpha[i], incoming[i])
            }
        case .subtract:
            for i in alpha.indices {
                alpha[i] = alpha[i] > incoming[i] ? (alpha[i] - incoming[i]) : 0
            }
        }
    }

    public mutating func selectRect(_ rect: IntRect, mode: SelectionCombineMode) {
        var buf = [UInt8](repeating: 0, count: alpha.count)
        let x0 = max(0, rect.x)
        let y0 = max(0, rect.y)
        let x1 = min(size.width, rect.maxX)
        let y1 = min(size.height, rect.maxY)
        if x0 < x1 && y0 < y1 {
            for y in y0..<y1 {
                let row = y * size.width
                for x in x0..<x1 {
                    buf[row + x] = 255
                }
            }
        }
        applyMask(buf, mode: mode)
    }

    public mutating func selectEllipse(_ rect: IntRect, mode: SelectionCombineMode) {
        var buf = [UInt8](repeating: 0, count: alpha.count)
        guard rect.width > 0 && rect.height > 0 else {
            applyMask(buf, mode: mode)
            return
        }
        let cx = Double(rect.x) + Double(rect.width) * 0.5
        let cy = Double(rect.y) + Double(rect.height) * 0.5
        let rx = Double(rect.width) * 0.5
        let ry = Double(rect.height) * 0.5

        let x0 = max(0, rect.x)
        let y0 = max(0, rect.y)
        let x1 = min(size.width, rect.maxX)
        let y1 = min(size.height, rect.maxY)
        if x0 < x1 && y0 < y1 {
            for y in y0..<y1 {
                let dy = (Double(y) + 0.5 - cy) / ry
                let dy2 = dy * dy
                if dy2 > 1.0 { continue }
                let row = y * size.width
                for x in x0..<x1 {
                    let dx = (Double(x) + 0.5 - cx) / rx
                    if dx * dx + dy2 <= 1.0 {
                        buf[row + x] = 255
                    }
                }
            }
        }
        applyMask(buf, mode: mode)
    }

    /// Scanline even-odd polygon fill for Lasso and Polygon Lasso tools.
    public mutating func selectPolygon(_ points: [(Float, Float)], mode: SelectionCombineMode) {
        var buf = [UInt8](repeating: 0, count: alpha.count)
        guard points.count >= 3 else {
            applyMask(buf, mode: mode)
            return
        }

        var minY = Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        for p in points {
            minY = min(minY, p.1)
            maxY = max(maxY, p.1)
        }
        let yStart = max(0, Int(floor(minY)))
        let yEnd = min(size.height - 1, Int(ceil(maxY)))
        guard yStart <= yEnd else {
            applyMask(buf, mode: mode)
            return
        }

        var intersections: [Float] = []
        intersections.reserveCapacity(points.count)

        for y in yStart...yEnd {
            let scanY = Float(y) + 0.5
            intersections.removeAll(keepingCapacity: true)

            var j = points.count - 1
            for i in 0..<points.count {
                let yi = points[i].1
                let yj = points[j].1
                if (yi < scanY && yj >= scanY) || (yj < scanY && yi >= scanY) {
                    let xi = points[i].0
                    let xj = points[j].0
                    let xCross = xi + (scanY - yi) / (yj - yi) * (xj - xi)
                    intersections.append(xCross)
                }
                j = i
            }

            intersections.sort()
            let row = y * size.width
            var k = 0
            while k + 1 < intersections.count {
                let x0 = max(0, Int(floor(intersections[k])))
                let x1 = min(size.width - 1, Int(ceil(intersections[k + 1])))
                if x0 <= x1 {
                    for x in x0...x1 {
                        buf[row + x] = 255
                    }
                }
                k += 2
            }
        }

        applyMask(buf, mode: mode)
    }

    /// Separable box-blur feathering.
    public mutating func feather(radius: Int) {
        let r = max(1, min(64, radius))
        let w = size.width
        let h = size.height
        let window = 2 * r + 1
        var temp = [UInt8](repeating: 0, count: alpha.count)

        // Horizontal pass
        for y in 0..<h {
            let row = y * w
            var sum = 0
            for dx in -r...r {
                let sx = max(0, min(w - 1, dx))
                sum += Int(alpha[row + sx])
            }
            for x in 0..<w {
                temp[row + x] = UInt8(sum / window)
                let removeX = max(0, min(w - 1, x - r))
                let addX = max(0, min(w - 1, x + r + 1))
                sum += Int(alpha[row + addX]) - Int(alpha[row + removeX])
            }
        }

        // Vertical pass
        for x in 0..<w {
            var sum = 0
            for dy in -r...r {
                let sy = max(0, min(h - 1, dy))
                sum += Int(temp[sy * w + x])
            }
            for y in 0..<h {
                alpha[y * w + x] = UInt8(sum / window)
                let removeY = max(0, min(h - 1, y - r))
                let addY = max(0, min(h - 1, y + r + 1))
                sum += Int(temp[addY * w + x]) - Int(temp[removeY * w + x])
            }
        }
    }

    public func boundingBox() -> IntRect? {
        var minX = size.width
        var minY = size.height
        var maxX = -1
        var maxY = -1
        for y in 0..<size.height {
            let row = y * size.width
            for x in 0..<size.width {
                if alpha[row + x] > 0 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX && maxY >= minY else { return nil }
        return IntRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// Extracts merged horizontal and vertical boundary segments `(x0, y0, x1, y1)` in document pixel coordinates
    /// for rendering true shape-hugging marching ants around any selection (ellipse, lasso, magic wand, etc.).
    /// Automatically subsamples large canvases so rendering stays fast at 4K+.
    public func contourSegments(maxGridDimension: Int = 512) -> [(Int, Int, Int, Int)] {
        let w = size.width
        let h = size.height
        let step = max(1, max(w, h) / maxGridDimension)
        let gw = (w + step - 1) / step
        let gh = (h + step - 1) / step

        var grid = [Bool](repeating: false, count: gw * gh)
        var anySelected = false
        for gy in 0..<gh {
            let sy = min(h - 1, gy * step + step / 2)
            let srcRow = sy * w
            let dstRow = gy * gw
            for gx in 0..<gw {
                let sx = min(w - 1, gx * step + step / 2)
                if alpha[srcRow + sx] >= 128 {
                    grid[dstRow + gx] = true
                    anySelected = true
                }
            }
        }
        guard anySelected else { return [] }

        @inline(__always)
        func inside(_ gx: Int, _ gy: Int) -> Bool {
            guard gx >= 0, gx < gw, gy >= 0, gy < gh else { return false }
            return grid[gy * gw + gx]
        }

        var segments: [(Int, Int, Int, Int)] = []
        segments.reserveCapacity(1024)

        // Horizontal boundary edges (merge contiguous runs)
        for gy in 0...gh {
            var runStart: Int? = nil
            for gx in 0..<gw {
                let isEdge = inside(gx, gy) != inside(gx, gy - 1)
                if isEdge {
                    if runStart == nil { runStart = gx }
                } else if let start = runStart {
                    let y = min(h, gy * step)
                    segments.append((min(w, start * step), y, min(w, gx * step), y))
                    runStart = nil
                }
            }
            if let start = runStart {
                let y = min(h, gy * step)
                segments.append((min(w, start * step), y, min(w, gw * step), y))
            }
        }

        // Vertical boundary edges (merge contiguous runs)
        for gx in 0...gw {
            var runStart: Int? = nil
            for gy in 0..<gh {
                let isEdge = inside(gx, gy) != inside(gx - 1, gy)
                if isEdge {
                    if runStart == nil { runStart = gy }
                } else if let start = runStart {
                    let x = min(w, gx * step)
                    segments.append((x, min(h, start * step), x, min(h, gy * step)))
                    runStart = nil
                }
            }
            if let start = runStart {
                let x = min(w, gx * step)
                segments.append((x, min(h, start * step), x, min(h, gh * step)))
            }
        }

        return segments
    }
}
