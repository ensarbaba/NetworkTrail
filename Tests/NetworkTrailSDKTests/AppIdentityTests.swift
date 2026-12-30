@testable import NetworkTrailSDK
import Testing

struct AppIdentityTests {
    @Test func appIDIsBundleIDAndDeviceID() {
        #expect(ClientHello.appID(bundleID: "com.example.Demo", deviceID: "SIM-A") == "com.example.Demo|SIM-A")
    }

    @Test func otherAppOrOtherDeviceGetsAnotherID() {
        let demo = ClientHello.appID(bundleID: "com.example.Demo", deviceID: "SIM-A")
        #expect(demo != ClientHello.appID(bundleID: "com.example.Shop", deviceID: "SIM-A"))
        #expect(demo != ClientHello.appID(bundleID: "com.example.Demo", deviceID: "SIM-B"))
    }

    @Test(arguments: [("iPhone15,4", "iPhone"), ("iPad16,3", "iPad")])
    func deviceTypeComesFromTheModel(model: String, type: String) {
        #expect(ClientHello.deviceType(ofModel: model) == type)
    }
}
