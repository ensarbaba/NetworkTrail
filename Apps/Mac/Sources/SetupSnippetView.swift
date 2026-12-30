import SwiftUI

/// Where the iOS app runs. Each one has its own setup.
enum SetupTarget: String, CaseIterable, Identifiable {
    case simulator = "Simulator"
    case iPhone = "iPhone"

    var id: Self { self }
}

/// Sheet with the steps that add NetworkTrail to an iOS app.
/// The Setup Snippet button in the bottom bar and File > Show Setup Snippet… open it.
struct SetupSnippetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var target = SetupTarget.simulator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SetupSnippetContent(target: $target, title: "Setup", style: .sheet, codeScrolls: false)
            HStack {
                Spacer()
                if target == .simulator {
                    CopyButton(title: "Copy Snippet", text: SimulatorSnippet.source)
                }
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onExitCommand {
            dismiss()
        }
    }
}

/// The main area until the first app connects in this run: the content of the Setup Snippet sheet
/// with larger text, in a centered column, with the title "Connect your first app".
struct FirstRunView: View {
    @Environment(SessionStore.self) private var store
    @Binding var target: SetupTarget

    var body: some View {
        // Without the scroll view, the steps set a minimum height, and the iPhone steps make the window taller.
        ScrollView {
            // The column is as wide as the longest snippet line, so that it can be centered. When the pane is
            // narrower, the column fills the pane and the code box scrolls sideways.
            ViewThatFits(in: .horizontal) {
                column(codeScrolls: false)
                    .fixedSize(horizontal: true, vertical: false)
                column(codeScrolls: true)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }

    private func column(codeScrolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SetupSnippetContent(
                target: $target, title: "Connect your first app", style: .firstRun, codeScrolls: codeScrolls
            )
            if target == .simulator {
                CopyButton(title: "Copy Snippet", text: SimulatorSnippet.source)
                    .controlSize(.large)
            } else if !store.clients.isEmpty {
                // An app is connected, so the request list waits behind these steps.
                Button("Done") {
                    target = .simulator
                }
                .controlSize(.large)
            }
        }
    }
}

/// The text sizes of `SetupSnippetContent`: compact in the sheet, larger on the first-run screen.
private struct SetupSnippetStyle {
    let titleFont: Font
    let textFont: Font
    let codeFont: Font

    static let sheet = SetupSnippetStyle(
        titleFont: .headline,
        textFont: .body,
        codeFont: .system(.callout, design: .monospaced)
    )
    static let firstRun = SetupSnippetStyle(
        titleFont: .largeTitle.weight(.semibold),
        textFont: .title3,
        codeFont: .system(.body, design: .monospaced)
    )
}

/// The title, the choice between Simulator and iPhone, and the steps for it.
private struct SetupSnippetContent: View {
    @Binding var target: SetupTarget
    let title: String
    let style: SetupSnippetStyle
    /// True: the code box scrolls sideways when it is narrower than the snippet, and the iPhone steps wrap.
    /// False: the content is never narrower than its longest line.
    let codeScrolls: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(style.titleFont)
            Text("NetworkTrail shows the URLSession traffic of Debug builds.")
                .foregroundStyle(.secondary)
            Picker("Your app runs in the Simulator or on an iPhone", selection: $target) {
                ForEach(SetupTarget.allCases) { target in
                    Text(target.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            switch target {
            case .simulator: simulatorSteps
            case .iPhone:
                IPhoneSetupSteps()
                    .frame(width: codeScrolls ? nil : 620, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(style.textFont)
    }

    /// The three steps, the snippet, and a warning when NetworkTrail is not in the Applications folder.
    private var simulatorSteps: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Copy the snippet.")
                Text("2. Paste it once into your app's launch code, for example App.init.")
                Text("3. Run a Debug build in the Simulator. The app shows in the sidebar.")
            }
            Group {
                if codeScrolls {
                    ScrollView(.horizontal) {
                        snippet
                    }
                } else {
                    snippet
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: .rect(cornerRadius: 6))
            // The snippet loads the framework from this fixed path, so another copy of the app does not help.
            if !FileManager.default.fileExists(atPath: SimulatorSnippet.frameworkPath) {
                Label {
                    Text("Move NetworkTrail to the Applications folder. The snippet loads it from there.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.15), in: .rect(cornerRadius: 6))
            }
        }
    }

    /// The snippet in its own lines: code does not wrap.
    private var snippet: some View {
        Text(SimulatorSnippet.source)
            .font(style.codeFont)
            .fixedSize()
            .textSelection(.enabled)
            .padding(10)
    }
}
