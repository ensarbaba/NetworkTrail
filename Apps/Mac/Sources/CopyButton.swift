import SwiftUI

/// Copies `text` and shows "Copied" for 2 seconds.
struct CopyButton: View {
    let title: String
    let text: String
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copied" : title) {
            Pasteboard.copy(text)
            isCopied = true
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}
