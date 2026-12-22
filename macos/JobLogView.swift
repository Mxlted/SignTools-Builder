import AppKit
import SwiftUI

struct JobLogView: View {
    let failure: Activity
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(failure.message)
                    .font(.system(size: 23, weight: .semibold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                if let detail = failure.detail {
                    Text(detail).foregroundStyle(Palette.muted).textSelection(.enabled)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            LogText(text: failure.log ?? "")
                .frame(height: 236)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.rule)
                }
            HStack(spacing: 8) {
                CopyButton(value: failure.log ?? "", label: "Copy Log", secret: false)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(ToolButtonStyle(.start))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(24).frame(width: 540)
        .background(Palette.surface)
        .tint(Palette.accent)
        .onExitCommand { dismiss() }
    }
}

/// AppKit's text view keeps long logs responsive and adds selection and ⌘F.
private struct LogText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.backgroundColor = Palette.paperColor
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.textColor = NSColor(Palette.ink)
        view.backgroundColor = Palette.paperColor
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.setAccessibilityLabel("Job log")
        view.string = text
        // The explanation is at the end.
        DispatchQueue.main.async { view.scrollToEndOfDocument(nil) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
