import SwiftUI
import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class PanelTests: XCTestCase {
    func testIndicatorNamesEachEnabledProviderAndItsHighestCurrentUsage() {
        let monitor = Monitor(demo: true)
        monitor.showDemo()
        let indicator = Indicator(model: monitor)
        for (provider, high) in [(Provider.claude, 62.0), (.codex, 21), (.gemini, 88)] {
            XCTAssertTrue(indicator.title.label.contains(L("%@ %@", provider.displayName, percent(high))))
        }
        monitor.flags.remove(Provider.codex.rawValue)
        monitor.values[.gemini] = []
        XCTAssertFalse(indicator.title.label.contains(Provider.codex.displayName))
        XCTAssertTrue(indicator.title.label.contains(L("%@ has no current data", Provider.gemini.displayName)))
    }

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
