import SwiftUI
import XCTest
@testable import Fumes

@MainActor
final class PanelTests: XCTestCase {
    // A janela da barra pode propor altura zero. Um ScrollView aceita e o painel vira uma faixa.
    func testPanelKeepsItsHeightInAWindow() {
        let monitor = Monitor(demo: true)
        monitor.showDemo()
        let size = NSHostingController(rootView: Panel(model: monitor)).sizeThatFits(in: .zero)
        XCTAssertEqual(size.width, 404)
        XCTAssertGreaterThan(size.height, 500)
        XCTAssertLessThan(size.height, 800)
    }
}
