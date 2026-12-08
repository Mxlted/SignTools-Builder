import SwiftUI

struct ConnectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address: String
    @State private var port: String
    @State private var key: String
    @State private var issue: String?
    private let addresses: [String]
    let running: Bool
    let save: (Connection) throws -> Void

    init(initial: Connection, running: Bool, save: @escaping (Connection) throws -> Void) {
        _address = State(initialValue: initial.address)
        _port = State(initialValue: String(initial.port))
        _key = State(initialValue: initial.key)
        addresses = Set(Connection.localInterfaces.map(\.address) + [initial.address, "127.0.0.1"]).sorted()
        self.running = running
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Connection Settings").font(.title2.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Listen on")
                    Picker("Listen on", selection: $address) {
                        ForEach(addresses, id: \.self) { ip in
                            Text(ip == "127.0.0.1" ? "This Mac (127.0.0.1)" : "Network (\(ip))").tag(ip)
                        }
                    }.labelsHidden()
                }
                GridRow {
                    Text("Port")
                    TextField("8090", text: $port).accessibilityLabel("Port")
                }
                GridRow {
                    Text("Authentication key")
                    SecureField("At least 8 characters", text: $key).accessibilityLabel("Authentication key")
                }
            }
            if address != "127.0.0.1" {
                Text("This address accepts HTTP connections from your network. Use it on a trusted network.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if running {
                Text("Saving changes restarts the builder and cancels any active job.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        let settings = Connection(address: address, port: Int(port) ?? 0, key: key)
                        try save(settings)
                        dismiss()
                    } catch {
                        issue = error.localizedDescription
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 435)
    }
}
