import Foundation
import Testing
@testable import AudioControl

private func release(_ version: String) throws -> Release {
    try Release.decode(Data("""
    {"tag_name": "v\(version)", "html_url": "https://github.com/x/y/releases/tag/v\(version)", "draft": false, "assets": [
      {"name": "notes.txt", "browser_download_url": "https://github.com/notes.txt"},
      {"name": "AudioControl-\(version).zip", "browser_download_url": "https://github.com/AudioControl.zip"}]}
    """.utf8))
}

@Test func readsRelease() throws {
    let release = try release("1.2.0")
    #expect(release.version == "1.2.0")
    #expect(release.zip?.lastPathComponent == "AudioControl.zip")
}

@Test func onlyOffersNewerVersions() throws {
    #expect(try release("1.10.0").isNewer(than: "1.9.3"))
    #expect(try !release("1.2.0").isNewer(than: "1.2.0"))
    #expect(try !release("1.1.9").isNewer(than: "1.2.0"))
}

@Test func refusesAppsWeDidNotSign() throws {
    // Signed by Apple, but not ours.
    #expect(throws: UpdateError.self) { try release("1.2.0").verify(URL(filePath: "/System/Applications/Calculator.app")) }
}
