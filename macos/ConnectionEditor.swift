import SwiftUI

struct ConnectionEditor: View {
    @ObservedObject var session: BuilderSession
    @Environment(\.dismiss) private var dismiss
    @State private var address: String
    @State private var port: String
    @State private var key: String
    @State private var issue: String?
    @State private var generated: String?
    private let addresses: [String]
    private let available: Set<String>

    init(initial: Connection, session: BuilderSession) {
        _address = State(initialValue: initial.address)
        _port = State(initialValue: String(initial.port))
        _key = State(initialValue: initial.key)
        available = Set(Connection.localInterfaces.map(\.address) + ["127.0.0.1"])
        addresses = available.union([initial.address]).sorted()
        self.session = session
    }

    private var draft: Connection { Connection(address: address, port: Int(port) ?? 0, key: key) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Edit connection")
                .font(.system(size: 23, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Listen on").fontWeight(.medium)
                        Picker("Listen on", selection: $address) {
                            ForEach(addresses, id: \.self) { ip in
                                Text(addressLabel(ip)).tag(ip)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Port").fontWeight(.medium)
                        TextField("8090", text: $port).accessibilityLabel("Port")
                            .frame(width: 86)
                    }
                }
                if !available.contains(address) {
                    Text("This address is no longer on this Mac. Choose another address.")
                        .font(.callout).foregroundStyle(Palette.accent)
                } else {
                    Text(draft.isLocal ? "Only SignTools on this Mac can reach the builder."
                         : "HTTP sends the key in clear text. Use a trusted network.")
                        .font(.callout).foregroundStyle(Palette.muted)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Authentication key").fontWeight(.medium)
                HStack(spacing: 10) {
                    SecureField("At least 8 characters", text: $key).accessibilityLabel("Authentication key")
                    Button(generated == key ? "Restore" : "Generate") {
                        if generated == key, let saved = session.connection {
                            key = saved.key
                            generated = nil
                        } else {
                            do {
                                key = try Connection.generateKey()
                                generated = key
                            } catch { issue = error.localizedDescription }
                        }
                    }
                    .buttonStyle(ToolButtonStyle(.small))
                    .help(generated == key ? "Restore your saved key" : "Generate a random authentication key")
                }
            }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(Palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(generated == key
                     ? "New key generated. Save, then copy the updated service config to your SignTools host."
                     : "After saving, update signer-cfg.yml on your SignTools host and restart SignTools.")
                    .font(.callout).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(ToolButtonStyle(.stop))
                    .keyboardShortcut(.cancelAction)
                Button(session.hasProcess ? "Save and Restart" : "Save") {
                    do {
                        if try session.save(draft) { dismiss() }
                    } catch { issue = error.localizedDescription }
                }
                .buttonStyle(ToolButtonStyle(.start))
                .keyboardShortcut(.defaultAction)
                .disabled(session.state == .stopping || draft == session.connection || !available.contains(address))
            }
        }
        .onChange(of: draft) { _ in issue = nil }
        .foregroundStyle(Palette.ink)
        .padding(24).frame(width: 456)
        .background(Palette.surface)
        .tint(Palette.accent)
    }

    private func addressLabel(_ ip: String) -> String {
        if !available.contains(ip) { return "Unavailable (\(ip))" }
        return ip.hasPrefix("127.") ? "This Mac only (\(ip))" : "Network (\(ip))"
    }
}
