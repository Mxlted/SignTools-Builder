import Foundation
import dnssd

@MainActor
final class BonjourDiscovery {
    private var service: DNSServiceRef?
    private var report: ((String, Activity.Kind) -> Void)?

    func publish(_ connection: Connection, report: @escaping (String, Activity.Kind) -> Void) {
        guard service == nil, !connection.address.hasPrefix("127.") else { return }
        guard let interface = Connection.localInterfaces.first(where: { $0.address == connection.address }) else {
            report("Bonjour could not find the selected network interface.", .failure)
            return
        }
        self.report = report
        // Register on the interface where the builder actually accepted its socket.
        var registration: DNSServiceRef?
        let result = DNSServiceRegister(&registration, 0, interface.index, "SignTools Builder", "_signtools._tcp",
                                        "local.", nil, UInt16(connection.port).bigEndian, 0, nil,
                                        { ref, flags, error, name, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let discovery = Unmanaged<BonjourDiscovery>.fromOpaque(context).takeUnretainedValue()
                guard discovery.service == ref else { return }
                if error != kDNSServiceErr_NoError {
                    discovery.failed(error)
                } else if flags & UInt32(kDNSServiceFlagsAdd) != 0, let name {
                    discovery.report?("Bonjour is advertising “\(String(cString: name))”.", .discovery)
                }
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        guard result == kDNSServiceErr_NoError, let registration else { failed(result); return }
        service = registration
        let scheduled = DNSServiceSetDispatchQueue(registration, .main)
        if scheduled != kDNSServiceErr_NoError { failed(scheduled) }
    }

    func stop() {
        if let service { DNSServiceRefDeallocate(service) }
        service = nil
        report = nil
    }

    private func failed(_ error: DNSServiceErrorType) {
        let detail = error == kDNSServiceErr_PolicyDenied
            ? "Allow SignTools Builder in Privacy & Security → Local Network, then restart the builder."
            : "Bonjour discovery is unavailable (\(error)). SignTools can use the builder URL."
        report?(detail, .failure)
        stop()
    }
}
