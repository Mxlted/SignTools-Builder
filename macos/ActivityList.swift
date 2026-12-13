import SwiftUI

struct ActivityList: View {
    @ObservedObject var session: BuilderSession
    @State private var jobsOnly = false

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
                        let lines = events.map { "\($0.date.formatted(date: .abbreviated, time: .standard))  \($0.message)" }
                        Clipboard.copy(lines.joined(separator: "\n"))
                    }
                    .disabled(events.isEmpty)
                    Divider()
                    Button("Clear History") { session.clearActivity() }
                        .disabled(!session.activity.contains { $0.kind != .job })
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
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(events) { event in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: event.kind.symbol)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(event.kind.tint)
                                    .frame(width: 18)
                                    .accessibilityHidden(true)
                                Text(event.message).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(event.date, format: .dateTime.hour().minute().second())
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(Palette.muted)
                                    .fixedSize()
                                    .help(event.date.formatted(date: .long, time: .standard))
                            }
                            .padding(.vertical, 9)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.trailing, 26)
                    .padding(.bottom, 16)
                }
                .padding(.trailing, -26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 17)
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
        case .failure, .jobFailure, .job: return Palette.accent
        default: return Palette.muted
        }
    }
}
