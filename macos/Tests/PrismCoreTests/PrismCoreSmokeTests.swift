import Testing
@testable import PrismCore

@Suite("PrismCore Smoke Tests")
struct PrismCoreSmokeTests {
    @Test("Build info constants are valid")
    func buildInfoConstants() {
        #expect(PrismBuildInfo.appName == "Prism Launcher")
        #expect(PrismBuildInfo.metaBaseURL.scheme == "https")
        #expect(!PrismBuildInfo.msaClientID.isEmpty)
    }
}
