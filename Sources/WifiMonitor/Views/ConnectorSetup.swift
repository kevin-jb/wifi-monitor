import AppKit
import SwiftUI
import WifiCore

/// Whether desktop apps can open packages, on the analysis page.
struct ConnectorPanel: View {
    @Environment(AnalysisModel.self) private var analysis

    var body: some View {
        Panel {
            PanelHeader(title: "Desktop Apps") {
                Button(analysis.connector.isOn ? "Change…" : "Set Up…") { analysis.isSettingUpApps = true }
            }
            PanelRow {
                Text("Let the Claude or ChatGPT app on this Mac open your packages, so that you don't have to copy them. It can also save its fixes here, if you allow that.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 720, alignment: .leading)
                if analysis.connector.isOn { Notice(text: status, symbol: "checkmark.circle.fill", tint: .good) }
                DamagedReplies()
            }
        }
    }

    private var status: String {
        let count = analysis.connector.shared(analysis.packages).count
        let last = analysis.lastRead.values.max { $0.date < $1.date }
        return [count == 0 ? "On, but no package is shared." : "On. \(Diagnosis.count(count, "package is", "packages are")) shared.",
                analysis.connector.allowsSaving ? "An AI can save its fixes." : nil, last.map { $0.label + "." }].compactMap { $0 }.joined(separator: " ")
    }
}

/// Everything about the helper that desktop apps use.
struct ConnectorSetup: View {
    private enum App { case claude, chatGPT }

    @Environment(AnalysisModel.self) private var analysis
    @ViewState private var app = App.claude

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { analysis.isSettingUpApps = false } label: { Label("AI Analysis", systemImage: "chevron.left") }.buttonStyle(.consoleLink).keyboardShortcut(.cancelAction)
            Text("Desktop Apps").pageTitle()
            Text("Claude and ChatGPT start a small helper that's part of WiFi Monitor. It can only read the packages you share here, also while WiFi Monitor is closed.")
                .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 640, alignment: .leading)
        }
        sharing
        if analysis.connector.isOn {
            saving
            setup
        }
        DamagedReplies()
    }

    private var sharing: some View {
        @Bindable var analysis = analysis
        return Panel {
            PanelHeader(title: "What they can read")
            PanelRow {
                Toggle("Let desktop apps open my packages", isOn: $analysis.connector.isOn).disabled(analysis.problem != nil)
                Notice(text: "Whatever an AI reads goes to Anthropic or OpenAI, under the privacy settings of your plan there. The helper runs on your Mac, but the AI doesn't.", symbol: "arrow.up.forward.circle", tint: .person)
                if analysis.connector.isOn {
                    Segments(options: [(true, "Every reviewed package"), (false, "Only the ones I choose")],
                             selection: Binding(get: { analysis.connector.chosen == nil }, set: { analysis.connector.chosen = $0 ? nil : Set(analysis.packages.map(\.number)) }))
                    if analysis.packages.isEmpty { Notice(text: "You have no package yet. Review one on the AI Analysis page, then press Share with Desktop Apps.") }
                }
            }
            if analysis.connector.isOn {
                ForEach(analysis.packages) { package in
                    Rule()
                    HStack(spacing: 16) {
                        if analysis.connector.chosen == nil { Text("Package \(package.number)").font(.strong) } else {
                            Toggle("Package \(package.number)", isOn: isChosen(package.number)).font(.strong)
                        }
                        if let date = package.date() { Stamp(date.formatted(date: .abbreviated, time: .shortened)) }
                        Spacer()
                        Text(analysis.lastRead[package.number]?.label ?? "Not read yet").font(.label).foregroundStyle(.muted)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
        }
    }

    private func isChosen(_ number: Int) -> Binding<Bool> {
        Binding(get: { analysis.connector.chosen?.contains(number) ?? true }, set: { isOn in
            var chosen = analysis.connector.chosen ?? []
            if isOn { chosen.insert(number) } else { chosen.remove(number) }
            analysis.connector.chosen = chosen
        })
    }

    private var saving: some View {
        @Bindable var analysis = analysis
        return Panel {
            PanelHeader(title: "What they can save")
            PanelRow {
                Toggle("Let an AI save its fixes here", isOn: $analysis.connector.maySave)
                Text("They appear in Suggestions as if you had pasted the reply. The AI can only add a list. It can't change or delete anything, and none of your Wi-Fi settings change.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 720, alignment: .leading)
                Notice(text: "Switching this off counts at once. After you switch it on, quit the AI's app and open it again.")
            }
        }
    }

    private var setup: some View {
        Panel {
            PanelHeader(title: "Connect an app") { Segments(options: [(.claude, "Claude"), (.chatGPT, "ChatGPT")], selection: $app) }
            PanelRow {
                if !FileManager.default.isExecutableFile(atPath: helper) {
                    Notice(text: "This build has no helper. Build the app with scripts/build-app.sh.", symbol: "exclamationmark.triangle", tint: .bad)
                }
                switch app {
                case .claude:
                    step(1, "In the Claude app, open Settings > Developer and press Edit Config. The Finder shows the file claude_desktop_config.json.")
                    step(2, "Open that file in TextEdit, replace what's in it with this text, and save.")
                    CopyBlock(text: ConnectorHelp.claude(helper: helper))
                    Notice(text: "If the file already lists other servers under mcpServers, keep them and add only the part that starts with \"wifi-monitor\".")
                    step(3, "Quit Claude with ⌘Q and open it again.")
                case .chatGPT:
                    step(1, "In the ChatGPT app, open Settings > MCP servers and press Add server.")
                    step(2, "As the name, enter wifi-monitor. Choose STDIO, and paste this as the command.")
                    CopyBlock(text: helper)
                    step(3, "Save, and let ChatGPT restart.")
                    Notice(text: "If ChatGPT can't start it, add this to the file .codex/config.toml in your home folder instead:")
                    CopyBlock(text: ConnectorHelp.chatGPT(helper: helper))
                }
                step(4, "Start a new chat and write: “\(ConnectorHelp.question)”")
                Notice(text: "If you move WiFi Monitor to another folder, do this again.")
            }
        }
    }

    private var helper: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/WifiConnector").path }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.measured).foregroundStyle(.instrument).frame(width: 14, alignment: .trailing)
            Text(text).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Text for another app, with a button to copy it.
private struct CopyBlock: View {
    var text: String
    @ViewState private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(text).font(.measured).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .padding(12).background(.paper).overlay { Rectangle().strokeBorder(.rule).allowsHitTesting(false) }
        .padding(.leading, 24).frame(maxWidth: 760, alignment: .leading)
        .onChange(of: text) { copied = false }
    }
}

private struct DamagedReplies: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis

    var body: some View {
        if analysis.damagedReplies > 0 {
            Notice(text: "\(Diagnosis.count(analysis.damagedReplies, "list", "lists")) that an AI saved can't be read. It's still in the folder \(model.store.path)/connector/replies. Ask the AI to save its fixes again, or paste its reply.",
                   symbol: "exclamationmark.triangle", tint: .bad).textSelection(.enabled)
        }
    }
}

private extension ConnectorFolder.Reading {
    var label: String { "Last read by \(source == .other ? app : source.name) \(date.formatted(.relative(presentation: .named)))" }
}
