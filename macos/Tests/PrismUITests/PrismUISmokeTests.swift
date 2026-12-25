import Foundation
import Testing
@testable import PrismUI
@testable import PrismCore

@Suite("PrismUI Smoke Tests")
struct PrismUISmokeTests {
    @Test("Loader badge styles cover all ModLoaderType cases")
    @MainActor
    func loaderBadgesCoverAllTypes() {
        for loader in ModLoaderType.allCases {
            let pill = LoaderBadgePill(loader: loader)
            #expect(!pill.iconName.isEmpty)
        }
    }
}
