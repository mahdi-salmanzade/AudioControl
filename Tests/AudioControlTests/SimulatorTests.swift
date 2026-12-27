import Testing
@testable import AudioControl

@Test func findsDeviceFolder() {
    let folder = "/Users/me/Library/Developer/CoreSimulator/Devices/977889B9-7C87-46F1-918F-32F4A1232B27"
    #expect(Simulator.deviceFolder(fromArgument: folder + "/data/var/run/launchd_bootstrap.plist")?.lastPathComponent
            == "977889B9-7C87-46F1-918F-32F4A1232B27")
    #expect(Simulator.deviceFolder(fromArgument: "launchd_sim") == nil)
}

@Test func picksDeviceSymbol() {
    #expect(Simulator.symbol(forType: "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB") == "ipad")
    #expect(Simulator.symbol(forType: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo") == "iphone")
    #expect(Simulator.symbol(forType: "com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm") == "applewatch")
    #expect(Simulator.symbol(forType: "") == "iphone")
}
