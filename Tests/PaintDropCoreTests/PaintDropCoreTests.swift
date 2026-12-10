import Testing
@testable import PaintDropCore

@Test func coreVersionExists() {
    #expect(!PaintDropCoreVersion.current.isEmpty)
}
