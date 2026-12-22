import SwiftUI

struct BuilderWindow: View {
    @ObservedObject var session: BuilderSession
    @ObservedObject var preferences: BuilderPreferences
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
        .sheet(isPresented: $preferences.editingConnection) {
            if let connection = session.connection {
                ConnectionEditor(initial: connection, session: session)
            }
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
            actions
        }
        .padding(.leading, 21).padding(.trailing, 26)
        .padding(.top, 10).padding(.bottom, 21)
    }

    // When trying again can't help yet, lead with what will.
    @ViewBuilder private var actions: some View {
        if session.state == .failed, let recovery = session.recovery {
            VStack(spacing: 8) {
                switch recovery {
                case .editConnection:
                    Button("Edit Connection") { preferences.editingConnection = true }
                        .buttonStyle(ToolButtonStyle(.start))
                case .copyCommand(let command):
                    CopyButton(value: command, label: "Copy Install Command", secret: false)
                        .help(command)
                }
                Button("Try Again", action: session.toggle)
                    .buttonStyle(.link).foregroundStyle(Palette.accent)
                    .disabled(!session.canToggle)
            }
            .fixedSize()
        } else {
            Button(action: session.toggle) {
                HStack(spacing: 8) {
                    Image(systemName: session.state == .failed ? "arrow.clockwise" : (session.isRunning ? "stop.fill" : "play.fill"))
                        .font(.system(size: 11, weight: .bold))
                    Text(session.actionName).lineLimit(1)
                }
            }
            .buttonStyle(ToolButtonStyle(session.isRunning ? .stop : .start))
            .fixedSize()
            .accessibilityLabel(session.actionName)
            .disabled(!session.canToggle)
        }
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
            Text(session.retrying ? "Restarting after a problem…" : session.state == .starting ? "Opening connection…" : "Closing connection…")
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
        if let settings = session.connection {
            if session.contact == nil && !session.addressMissing {
                setup(settings)
            } else {
                connection(settings)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading("Connection")
                Text("Connection unavailable").foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20).padding(.bottom, 18)
        }
    }

    /// Until SignTools connects, the steps that get it there take the place of the details.
    private func setup(_ settings: Connection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                SectionHeading(session.hasConnectedBefore ? "Update SignTools" : "Connect SignTools")
                Spacer()
                editButton
            }
            SetupSteps(local: settings.isLocal) {
                CopyButton(value: settings.serviceConfiguration, label: "Copy Service Config", secret: true)
            }
            Rule()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                connectionRow("Builder URL", symbol: "link", value: settings.url, copyLabel: "Copy URL")
            }
        }
        .padding(.top, 20).padding(.bottom, 12)
    }

    private func connection(_ settings: Connection) -> some View {
        let expanded = preferences.showingConnection || session.addressMissing
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if session.addressMissing {
                    SectionHeading("Connection")
                } else {
                    Button { preferences.showingConnection.toggle() } label: {
                        HStack(spacing: 7) {
                            SectionHeading("Connection")
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.muted)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Connection details")
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .help(expanded ? "Hide connection details" : "Show connection details")
                }
                if expanded {
                    Button { showingHelp = true } label: {
                        Image(systemName: "info.circle").font(.system(size: 13))
                    }
                    .buttonStyle(ToolButtonStyle(.icon))
                    .accessibilityLabel("How to connect SignTools")
                    .help("How to connect SignTools")
                    .popover(isPresented: $showingHelp, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeading("Connect SignTools")
                            SetupSteps(local: settings.isLocal) { EmptyView() }
                        }
                        .foregroundStyle(Palette.ink)
                        .padding(20).frame(width: 340)
                        .background(Palette.surface)
                    }
                    Spacer()
                    CopyButton(value: settings.serviceConfiguration, label: "Copy Service Config", secret: true)
                    editButton
                } else {
                    Spacer()
                    contactText.foregroundStyle(Palette.muted)
                }
            }
            .frame(minHeight: 28)
            if expanded {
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
            }
        }
        .padding(.vertical, expanded ? 18 : 11)
    }

    private var editButton: some View {
        Button { preferences.editingConnection = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "pencil").font(.system(size: 12, weight: .medium))
                Text("Edit")
            }
        }
        .buttonStyle(ToolButtonStyle(.small))
        .accessibilityLabel("Edit Connection")
        .disabled(session.state == .stopping)
    }

    @ViewBuilder private var contactText: some View {
        if let contact = session.contact {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Self.lastContact(contact.date, now: context.date))
            }
            .help("From \(contact.source), \(contact.date.formatted(date: .long, time: .shortened))")
        } else {
            Text("Not connected yet")
        }
    }

    private var contactRow: some View {
        GridRow {
            Image(systemName: "server.rack").font(.system(size: 13))
                .frame(width: 18).foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text("SignTools").foregroundStyle(Palette.muted)
            contactText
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

struct SetupSteps<Accessory: View>: View {
    let local: Bool
    @ViewBuilder let copy: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1) {
                HStack(spacing: 12) {
                    Text("Copy the service config.")
                    copy
                }
            }
            step(2) {
                Text("On your SignTools host, merge it into **signer-cfg.yml**. Set **server_url** to an address this Mac can reach.")
            }
            step(3) { Text("Restart SignTools. This window changes when it connects.") }
            Text(local ? "If SignTools runs on another computer, click **Edit** first and choose a network address."
                 : "The key travels over HTTP. Use a trusted network.")
                .font(.callout).foregroundStyle(Palette.muted)
                .padding(.leading, 30)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step<Content: View>(_ number: Int, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(Palette.muted).frame(width: 18)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
}
