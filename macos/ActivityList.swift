import SwiftUI

struct ActivityList: View {
    @ObservedObject var session: BuilderSession
    @State private var jobsOnly = false
    @State private var openLog: Activity?
    @Environment(\.undoManager) private var undoManager

    private var events: [Activity] {
        jobsOnly ? session.activity.filter { $0.kind.isJob } : session.activity
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                SectionHeading("Activity")
                Spacer()
                Picker("Activity filter", selection: $jobsOnly) {
                    Text("All").tag(false)
                    Text("Jobs").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small)
                .tint(Palette.selection)
                .frame(width: 104)
                Menu {
                    Button("Copy \(jobsOnly ? "Job History" : "Activity")") {
                        let lines = events.map { "\($0.date.formatted(date: .abbreviated, time: .standard))  \($0.message)" + ($0.detail.map { ": " + $0 } ?? "") }
                        Clipboard.copy(lines.joined(separator: "\n"))
                    }
                    .disabled(events.isEmpty)
                    Divider()
                    Button("Clear History", action: clear)
                        .disabled(!session.activity.contains { $0.kind != .job })
                    if !session.cleared.isEmpty {
                        Button("Undo Clear History", action: undoClear)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
                .tint(Palette.muted).help("Activity options")
                .accessibilityLabel("Activity options")
                .padding(.trailing, 4)
            }
            if events.isEmpty {
                Text(jobsOnly ? "Signing jobs will appear here." : "No activity yet.")
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 10)
            } else {
                GeometryReader { area in ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(events) { event in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: event.kind.symbol)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(event.kind.tint)
                                    .frame(width: 18)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(event.message).textSelection(.enabled)
                                    if let detail = event.detail {
                                        Text(detail).textSelection(.enabled)
                                            .font(.callout).foregroundStyle(Palette.muted)
                                            .lineLimit(4).help(detail)
                                    }
                                    if event.kind == .job {
                                        Button(session.cancelling ? "Cancelling…" : "Cancel Job") { session.confirmCancelJob() }
                                            .buttonStyle(.link).font(.callout)
                                            .foregroundStyle(session.cancelling ? Palette.muted : Palette.accent)
                                            .disabled(session.cancelling)
                                    }
                                    if event.log?.isEmpty == false {
                                        Button("Show Log") { openLog = event }
                                            .buttonStyle(.link).font(.callout)
                                            .foregroundStyle(Palette.accent)
                                            .accessibilityLabel("Show log for \(event.message)")
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text(Self.time(event.date))
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(Palette.muted)
                                    .fixedSize()
                                    .help(event.date.formatted(date: .long, time: .standard))
                            }
                            .padding(.vertical, 9)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    // A fixed width keeps times in line whether or not a scroll bar takes up space.
                    .frame(width: max(0, area.size.width - 26))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 16)
                } }
                .padding(.trailing, -26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 17)
        .sheet(item: $openLog) { JobLogView(failure: $0) }
    }

    private static func time(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .standard) }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func clear() {
        session.clearActivity()
        undoManager?.registerUndo(withTarget: session) { session in
            MainActor.assumeIsolated { session.restoreActivity() }
        }
        undoManager?.setActionName("Clear History")
    }

    private func undoClear() {
        undoManager?.removeAllActions(withTarget: session)
        session.restoreActivity()
    }
}

private extension Activity.Kind {
    var symbol: String {
        switch self {
        case .service: return "power"
        case .discovery: return "antenna.radiowaves.left.and.right"
        case .job: return "signature"
        case .success: return "checkmark.circle.fill"
        case .cancelled: return "minus.circle"
        case .jobFailure, .failure: return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .success: return Palette.green
        case .failure, .jobFailure: return Palette.accent
        case .job: return Palette.ink
        default: return Palette.muted
        }
    }
}
