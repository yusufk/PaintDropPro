import Testing
@testable import PaintDropRender

@Test func renderInfoDoesNotCrash() {
    #expect(!PaintDropRenderInfo.defaultDeviceName().isEmpty)
}
