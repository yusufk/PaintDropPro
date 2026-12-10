import Foundation
import Metal
import PaintDropCore

public enum PaintDropRenderInfo {
    public static func defaultDeviceName() -> String {
        MTLCreateSystemDefaultDevice()?.name ?? "Unavailable"
    }
}
