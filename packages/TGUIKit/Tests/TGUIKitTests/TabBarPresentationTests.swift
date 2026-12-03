import XCTest
import AppKit
import ColorPalette
@testable import TGUIKit

final class TabBarPresentationTests: XCTestCase {
    override func tearDown() {
        PeerNameColorProvider.install()
        super.tearDown()
    }

    func testPeerColorProviderReentrancyAndOriginalScopeRestore() {
        let colors = PeerNameColors.Colors(main: .red, secondary: .green, tertiary: .blue)
        PeerNameColorProvider.install { _ in
            PeerNameColorProvider.install()
            return .black
        }
        XCTAssertEqual(colors.main, .black)
        XCTAssertEqual(colors.main, .red)
        PeerNameColorProvider.install(enabled: false, transform: { _ in .white })
        XCTAssertFalse(PeerNameColorProvider.isEnabled)
        enum Failure: Error { case expected }
        XCTAssertThrowsError(try PeerNameColorProvider.withOriginalColors {
            XCTAssertEqual(colors.main, .red)
            PeerNameColorProvider.withOriginalColors { XCTAssertEqual(colors.secondary, .green) }
            XCTAssertEqual(colors.tertiary, .blue)
            throw Failure.expected
        })
        XCTAssertEqual(colors.main, .white)
        PeerNameColorProvider.install()
        XCTAssertTrue(PeerNameColorProvider.isEnabled)
        XCTAssertEqual(colors.main, .red)
    }
}
