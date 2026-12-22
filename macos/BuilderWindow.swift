import SwiftUI

struct BuilderWindow: View {
    @ObservedObject var session: BuilderSession
    @ObservedObject var preferences: BuilderPreferences
    @State private var editing = false
    @State private var showingHelp = false

    var body: some View {
        VStack(spacing: 0) {
            status
            Rule()
            VStack(spacing: 0) {
                connectionSection
                Rule()
                ActivityList(session: session)
            }
            .padding(.horizontal, 26)
            .background(Palette.surface)
        }
        .foregroundStyle(Palette.ink)
        .background(Palette.paper.ignoresSafeArea())
        .tint(Palette.accent)
        .sheet(isPresented: $editing) {
            if let connection = session.connection {
                ConnectionEditor(initial: connection, session: session)
            }
        }
        .sheet(isPresented: $preferences.showingSettings) {
            SettingsView(preferences: preferences)
        }
    }

    private var status: some View {
        HStack(spacing: 18) {
            SigningStamp(state: session.state)
            VStack(alignment: .leading, spacing: 7) {
                Text(session.title)
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .tracking(-0.7)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    statusDetail
                }
                .foregroundStyle(Palette.muted)
                .font(.system(size: 13, weight: .medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: session.toggle) {
                HStack(spacing: 8) {
                    Image(systemName: session.state == .failed ? "arrow.clockwise" : (session.hasProcess ? "stop.fill" : "play.fill"))
                        .font(.system(size: 11, weight: .bold))
                    Text(session.actionName).lineLimit(1)
                }
            }
            .buttonStyle(ToolButtonStyle(session.hasProcess ? .stop : .start))
            .fixedSize()
            .accessibilityLabel(session.actionName)
            .disabled(!session.canToggle)
        }
        .padding(.leading, 21).padding(.trailing, 26)
        .padding(.top, 10).padding(.bottom, 21)
    }

    @ViewBuilder private var statusDetail: some View {
        if session.addressMissing && (session.state == .listening || session.state == .failed) {
            problemText(session.addressProblem)
        } else {
            stateDetail
        }
    }

    private func problemText(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(Palette.accent)
            .font(.callout)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .help(text)
    }

    @ViewBuilder private var stateDetail: some View {
        switch session.state {
        case .starting, .stopping:
            ProgressView().controlSize(.small)
            Text(session.state == .starting ? "Opening connection…" : "Closing connection…")
        case .listening:
            Circle().fill(Palette.green).frame(width: 8, height: 8)
            Text("Online")
            Text("·").accessibilityHidden(true)
            if session.lastJobFailed {
                Text("Last job failed").foregroundStyle(Palette.accent)
            } else {
                Text(session.connection?.isLocal == true ? "This Mac only" : "Local network")
            }
        case .signing:
            ProgressView().controlSize(.small)
            if let start = session.jobStarted {
                Text(start, style: .timer).monospacedDigit().fixedSize()
            }
            if session.queued > 0 {
                Text("·").accessibilityHidden(true)
                Text("\(session.queued) queued")
            }
        case .stopped:
            Circle().strokeBorder(Palette.muted, lineWidth: 1.5).frame(width: 8, height: 8)
            Text("Offline")
            Text("·").accessibilityHidden(true)
            Text("Not accepting jobs")
        case .failed:
            problemText(session.problem ?? "Check Activity for details.")
        }
    }

    @ViewBuilder private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                SectionHeading("Connection")
                Button { showingHelp = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 13))
                }
                .buttonStyle(ToolButtonStyle(.icon))
                .accessibilityLabel("How to connect SignTools")
                .help("How to connect SignTools")
                .popover(isPresented: $showingHelp, arrowEdge: .bottom) {
                    ConnectionHelp(local: session.connection?.isLocal == true)
                }
                Spacer()
                if let settings = session.connection {
                    CopyButton(value: settings.serviceConfiguration, label: "Copy Service Config", secret: true)
                    Button { editing = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "pencil").font(.system(size: 12, weight: .medium))
                            Text("Edit")
                        }
                    }
                    .buttonStyle(ToolButtonStyle(.small))
                    .accessibilityLabel("Edit Connection")
                    .disabled(session.state == .stopping)
                }
            }
            if let settings = session.connection {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    connectionRow("Builder URL", symbol: "link", value: settings.url, copyLabel: "Copy URL")
                    if session.addressMissing, let address = session.newAddress {
                        GridRow {
                            Color.clear.frame(width: 18, height: 1)
                            Color.clear.frame(width: 1, height: 1)
                            Button("Use \(address)") { session.useNewAddress() }
                                .buttonStyle(ToolButtonStyle(.small))
                                .help("Listen on this Mac’s current address and restart the builder")
                                .padding(.bottom, 4)
                        }
                    }
                    connectionRow("Authentication key", symbol: "key", value: settings.key, copyLabel: "Copy Key", secret: true)
                    contactRow
                }
            } else {
                Text("Connection unavailable").foregroundStyle(Palette.muted)
            }
        }
        .padding(.top, 20).padding(.bottom, 18)
    }

    private var contactRow: some View {
        GridRow {
            Image(systemName: "server.rack").font(.system(size: 13))
                .frame(width: 18).foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text("SignTools").foregroundStyle(Palette.muted)
            Group {
                if let contact = session.contact {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(Self.lastContact(contact.date, now: context.date))
                    }
                    .help("From \(contact.source), \(contact.date.formatted(date: .long, time: .shortened))")
                } else {
                    Text("Not connected yet. Copy the service config, then restart SignTools.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            Color.clear.frame(width: 28, height: 1)
        }
    }

    private static func lastContact(_ date: Date, now: Date) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "Connected just now" }
        let formatter = RelativeDateTimeFormatter()
        return "Last connected " + formatter.localizedString(for: date, relativeTo: now)
    }

    private func connectionRow(_ label: String, symbol: String, value: String, copyLabel: String,
                               secret: Bool = false) -> some View {
        GridRow {
            Image(systemName: symbol).font(.system(size: 13))
                .frame(width: 18).foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text(label).foregroundStyle(Palette.muted)
                .padding(.trailing, 18)
                .fixedSize()
            Group {
                if secret {
                    Text("•••• •••• ••••").accessibilityLabel("Hidden")
                } else {
                    Text(value).textSelection(.enabled)
                }
            }
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(value: value, label: copyLabel, secret: secret, compact: true)
        }
    }
}

private struct ConnectionHelp: View {
    let local: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Connect SignTools")
            if local {
                Text("If SignTools runs on another computer, click **Edit** and choose a network address.")
            }
            Text("Click **Copy Service Config**. Merge the copied block into **signer-cfg.yml** on your SignTools host, then restart SignTools.")
            Text("The key travels over HTTP. Use a trusted network.")
                .foregroundStyle(Palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Palette.ink)
        .padding(20).frame(width: 308)
        .background(Palette.surface)
    }
}
