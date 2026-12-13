import AppKit
import SwiftUI

@MainActor
enum Clipboard {
    @discardableResult
    static func copy(_ value: String, secret: Bool = false) -> Bool {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: secret ? [.currentHostOnly] : [])
        if secret { board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) }
        return board.setString(value, forType: .string)
    }
}

struct CopyButton: View {
    let value: String
    let label: String
    let secret: Bool
    var compact = false
    @State private var copied = false

    var body: some View {
        Button {
            copied = Clipboard.copy(value, secret: secret)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: compact ? 13 : 11, weight: .medium))
                    .foregroundStyle(copied ? Palette.green : Palette.muted)
                    .frame(width: compact ? 16 : 12)
                if !compact {
                    ZStack {
                        Text(label).opacity(copied ? 0 : 1)
                        if copied { Text("Copied").foregroundStyle(Palette.green) }
                    }
                }
            }
        }
        .buttonStyle(ToolButtonStyle(compact ? .icon : .small))
        .help(copied ? "Copied" : label)
        .accessibilityLabel(copied ? "Copied" : label)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { copied = false }
        }
    }
}
