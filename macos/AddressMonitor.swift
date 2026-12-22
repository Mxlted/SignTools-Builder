import Foundation
import SystemConfiguration

/// Reports when any network interface gains, loses or changes its IPv4 address.
@MainActor
final class AddressMonitor {
    private var store: SCDynamicStore?
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                            retain: nil, release: nil, copyDescription: nil)
        store = SCDynamicStoreCreate(nil, "SignTools Builder" as CFString, { _, _, info in
            guard let info else { return }
            MainActor.assumeIsolated {
                Unmanaged<AddressMonitor>.fromOpaque(info).takeUnretainedValue().changed()
            }
        }, &context)
        guard let store else { return }
        SCDynamicStoreSetNotificationKeys(store, nil, ["State:/Network/Interface/[^/]+/IPv4"] as CFArray)
        SCDynamicStoreSetDispatchQueue(store, .main)
    }

    deinit {
        if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
    }
}
