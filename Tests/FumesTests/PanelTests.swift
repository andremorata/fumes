import SwiftUI
import XCTest
import FumesCore
@testable import Fumes

@MainActor
final class PanelTests: XCTestCase {
    func testMenuLogosRenderAtMenuSize() throws {
        for provider in Provider.allCases {
            let logo = try XCTUnwrap(Indicator.logos[provider])
            let renderer = ImageRenderer(content: Image(nsImage: logo))
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            XCTAssertEqual(bitmap.pixelsWide, 15)
            XCTAssertEqual(bitmap.pixelsHigh, 15)
            let ink = (0..<15).flatMap { x in
                (0..<15).compactMap { y in bitmap.colorAt(x: x, y: y)?.alphaComponent }
            }.reduce(0, +)
            XCTAssertGreaterThan(ink, 30, provider.rawValue)
            XCTAssertLessThan(ink, 200, provider.rawValue)
        }
    }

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
