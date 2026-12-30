import dnssd
import Network
import Testing

@MainActor
struct IPhoneFinderTests {
    @Test(arguments: [
        ("My iPhone", "My iPhone"),
        ("My iPhone (2)", "My iPhone"),
        ("iPhone (Work) 2", "iPhone (Work) 2"),
    ])
    func deviceNameIsTheServiceNameWithoutTheNumber(service: String, device: String) {
        let app = NWEndpoint.service(name: service, type: NetworkTrailService.type, domain: "local.", interface: nil)
        #expect(IPhoneFinder.deviceName(of: app) == device)
    }

    @Test func onlyThePolicyErrorIsADeniedAccess() {
        #expect(IPhoneFinder.isAccessDenied(.waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied)))))
        #expect(!IPhoneFinder.isAccessDenied(.waiting(.dns(DNSServiceErrorType(kDNSServiceErr_NoSuchName)))))
        #expect(!IPhoneFinder.isAccessDenied(.ready))
    }
}
