import AppKit
import SwiftUI

struct CopyButton: View {
    let value: String
    let label: String
    let secret: Bool
    var compact = false
    @State private var copied = false

    var body: some View {
        Group {
            if compact {
                Button(action: copy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium)).frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            } else {
                Button(action: copy) {
                    Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
        }
        .help(copied ? "Copied" : label)
        .accessibilityLabel(copied ? "Copied" : label)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { copied = false }
        }
    }

    private func copy() {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: secret ? [.currentHostOnly] : [])
        if secret { board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) }
        copied = board.setString(value, forType: .string)
    }
}
