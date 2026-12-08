import AppKit
import SwiftUI

struct BuilderWindow: View {
    @ObservedObject var session: BuilderSession
    @State private var editing = false
    private static let mark: NSImage = Bundle.main.url(forResource: "Mark", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 22) {
                connectionSection
                activitySection
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 540, minHeight: 390)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $editing) {
            if let settings = session.connection {
                ConnectionEditor(initial: settings, running: session.hasProcess, save: session.save)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 13) {
                Image(nsImage: Self.mark)
                    .renderingMode(.original).resizable().interpolation(.high)
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("SignTools Builder")
                        .font(.system(size: 28, weight: .semibold)).tracking(-0.65)
                        .foregroundStyle(.primary)
                    HStack(spacing: 9) {
                        HStack(spacing: 6) {
                            if session.state == .starting || session.state == .stopping {
                                ProgressView().controlSize(.mini)
                            } else {
                                Circle().fill(session.state.indicator).frame(width: 7, height: 7)
                            }
                            Text(session.state.label).fontWeight(.semibold)
                        }
                        if let settings = session.connection {
                            Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 12)
                            Text(settings.address.hasPrefix("127.") ? "This Mac" : "Local network")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Button {
                    if session.hasProcess { session.stop() } else { session.start() }
                } label: {
                    Label(session.hasProcess ? "Stop Builder" : "Start Builder",
                          systemImage: session.hasProcess ? "stop.fill" : "play.fill")
                }
                .buttonStyle(ServiceButtonStyle(running: session.hasProcess))
                .disabled(session.state == .stopping)
            }
            if session.state == .failed, let problem = session.problem {
                Text(problem).font(.callout).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 17).padding(.trailing, 24).padding(.vertical, 14)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                sectionTitle("Connection")
                Spacer()
                if let settings = session.connection {
                    CopyButton(value: settings.serviceConfiguration, label: "Copy Service Config", secret: true)
                    Button { editing = true } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                        .accessibilityLabel("Edit Connection")
                        .disabled(session.state == .stopping)
                }
            }
            .controlSize(.small)
            HStack(spacing: 18) {
                connectionField("Builder URL", symbol: "link", value: session.connection?.url,
                                copyLabel: "Copy URL")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider().frame(height: 40)
                connectionField("Authentication key", symbol: "key", value: session.connection?.key,
                                copyLabel: "Copy Key", secret: true)
                    .frame(width: 171, alignment: .leading)
            }
            .padding(16)
            .background(ConsolePanel())
        }
    }

    private func connectionField(_ label: String, symbol: String, value: String?,
                                 copyLabel: String, secret: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(label, systemImage: symbol)
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(value.map { secret ? "•••• •••• ••••" : $0 } ?? "Unavailable")
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if let value {
                    CopyButton(value: value, label: copyLabel, secret: secret, compact: true)
                }
            }
        }
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionTitle("Activity")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if session.activity.isEmpty {
                        Text("No activity yet.").font(.callout).foregroundStyle(.secondary).padding(16)
                    }
                    ForEach(session.activity) { item in
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: item.kind.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(item.kind.tint)
                                .frame(width: 26, height: 26)
                                .accessibilityHidden(true)
                            Text(item.message).font(.callout).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(item.date, format: .dateTime.hour().minute().second())
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        if item.id != session.activity.last?.id { Divider().padding(.leading, 50) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ConsolePanel())
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 15, weight: .semibold)).tracking(-0.25)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension Color {
    static let builderAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.62, green: 0.65, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.28, green: 0.33, blue: 0.83, alpha: 1)
    })
}

private struct ConsolePanel: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10)))
    }
}

private struct ServiceButtonStyle: ButtonStyle {
    let running: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(running ? Color.primary : Color.white)
            .padding(.horizontal, 13).frame(height: 33)
            .background(running ? Color.primary.opacity(0.065) : Color(red: 0.28, green: 0.33, blue: 0.83),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

private extension BuilderState {
    var label: String {
        switch self {
        case .starting: return "Starting"
        case .listening: return "Online"
        case .signing: return "Signing"
        case .stopping: return "Stopping"
        case .stopped: return "Offline"
        case .failed: return "Unavailable"
        }
    }

    var indicator: Color {
        switch self {
        case .listening: return .green
        case .signing: return .builderAccent
        case .failed: return .orange
        default: return .gray
        }
    }
}

private extension Activity.Kind {
    var symbol: String {
        switch self {
        case .service: return "power"
        case .discovery: return "network"
        case .job: return "signature"
        case .success: return "checkmark"
        case .failure: return "exclamationmark.triangle"
        }
    }

    var tint: Color {
        switch self {
        case .service: return .secondary
        case .job, .discovery: return .builderAccent
        case .success: return .green
        case .failure: return .orange
        }
    }
}
