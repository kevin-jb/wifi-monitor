import AppKit
import SwiftUI
import WifiCore

/// Everything an AI would get. Only from here can a package leave the app.
struct PackageReview: View {
    private enum Version { case readable, exact }

    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    var review: AnalysisModel.Review

    @ViewState private var version = Version.readable
    @ViewState private var file: TextFile?
    @ViewState private var exporting = false
    @ViewState private var copied = false

    var body: some View {
        header
        if copied { Notice(text: "Copied. Paste it into a new chat in Claude, ChatGPT or another AI.", symbol: "checkmark.circle.fill", tint: .good) }
        if analysis.sharesReview {
            Notice(text: "Desktop apps can open it. In Claude or ChatGPT, write: “Open package-\(review.number) in WiFi Monitor and tell me what to fix first.”", symbol: "checkmark.circle.fill", tint: .good).textSelection(.enabled)
        }
        contents
        words
        everything
            .fileExporter(isPresented: $exporting, document: file, contentType: file?.type ?? TextFile.markdown, defaultFilename: "Wi-Fi package \(review.number)") { result in
                switch result {
                case .success: _ = analysis.keep()
                case .failure(let error): model.errorMessage = error.localizedDescription
                }
            }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Button { analysis.closeReview() } label: { Label("AI Analysis", systemImage: "chevron.left") }.buttonStyle(.consoleLink).keyboardShortcut(.cancelAction)
                Text("Package \(review.number)").pageTitle()
                Text(review.isKept ? "Made on \(review.date.formatted(date: .abbreviated, time: .shortened)). It stays as it is, so that an AI's answer always fits it."
                     : "This is what an AI would get. Nothing has left this Mac. Once you copy, export, save or share it, it's kept as package \(review.number) and doesn't change any more.")
                    .foregroundStyle(.ink2).lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if analysis.connector.isOn, !analysis.sharesReview { Button("Share with Desktop Apps") { analysis.shareReview() } }
                Button("Save JSON…") { export(TextFile(json: review.draft.json)) }.help("Only the data, without the instructions and tables")
                Button("Export for AI…") { export(TextFile(text: review.text)) }
                Button("Copy for AI") { copy() }.buttonStyle(.consolePrimary)
            }
            .padding(.top, 28)
        }
    }

    private var contents: some View {
        let new = analysis.previous?.newKinds(in: review.draft.package) ?? []
        return Panel {
            PanelHeader(title: "What's in it") { Text("\(kilobytes(review.text.utf8.count)) KB").font(.measured).foregroundStyle(.muted) }
            PanelRow {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(review.draft.package.contains, id: \.self) { kind in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.muted).accessibilityHidden(true)
                            Text(kind.prefix(1).uppercased() + kind.dropFirst())
                            if new.contains(kind) { Text("New").font(.label).foregroundStyle(.person) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if let previous = analysis.previous, !new.isEmpty { Notice(text: "What's marked New wasn't in package \(previous.number), so have a closer look at it.") }
                if review.text.utf8.count > PackageExport.longText {
                    Notice(text: "Some chats cut a pasted text this long. Use Export for AI and attach the file instead.", symbol: "exclamationmark.triangle", tint: .person)
                }
            }
        }
    }

    private var words: some View {
        @Bindable var analysis = analysis
        return Panel {
            PanelHeader(title: "Names and your own words")
            PanelRow {
                Toggle("Replace the names of rooms, spots and access points", isOn: $analysis.hidesNames).disabled(review.isKept)
                if !review.draft.replaced.isEmpty {
                    Text("Replaced in what you typed").font(.label).foregroundStyle(.muted)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        ForEach(review.draft.replaced, id: \.self) { replacement in
                            GridRow {
                                Text(replacement.old).foregroundStyle(.ink2)
                                Label(replacement.new, systemImage: "arrow.right")
                            }
                        }
                    }
                }
                Notice(text: "The app never includes addresses and the names of networks. It can't recognise people's names or other private details, so check your own words below.")
            }
        }
    }

    private var everything: some View {
        Panel {
            PanelHeader(title: "Everything an AI gets") {
                Segments(options: [(.readable, "Readable"), (.exact, "Exact text")], selection: $version)
            }
            switch version {
            case .readable: ReadableVersion(sections: review.sections)
            case .exact: LongText(text: review.text).frame(height: 520)
            }
        }
    }

    // MARK: Leaving the app

    private func copy() {
        guard analysis.keep() else { return }
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(review.text, forType: .string)
    }

    private func export(_ file: TextFile) {
        self.file = file
        exporting = true
    }

    private func kilobytes(_ bytes: Int) -> Int { max(1, Int((Double(bytes) / 1000).rounded())) }
}

private struct ReadableVersion: View {
    var sections: [PackageExport.Section]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(sections) { section in
                if section.id != sections.first?.id { Rule() }
                VStack(alignment: .leading, spacing: 10) {
                    Text(section.title).font(.strong).accessibilityAddTraits(.isHeader)
                    ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .text(let text): Text(text)
                        case .list(let items): ForEach(Array(items.enumerated()), id: \.offset) { Text($0.element) }
                        case .table(let titles, let rows): PlainTable(titles: titles, rows: rows)
                        }
                    }
                }
                .foregroundStyle(.ink2).textSelection(.enabled)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Scrolls sideways if it's wider than the page.
private struct PlainTable: View {
    var titles: [String]
    var rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 6) {
                GridRow { ForEach(Array(titles.enumerated()), id: \.offset) { Text($0.element).font(.label).foregroundStyle(.muted) } }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow { ForEach(Array(row.enumerated()), id: \.offset) { cell($0.element) } }
                }
            }
            .padding(.bottom, 8)
        }
    }

    /// Long ones wrap, because the table could get any width otherwise.
    private func cell(_ text: String) -> some View {
        let isLong = text.count > 36
        return Text(text.withMinusSigns).fixedSize(horizontal: !isLong, vertical: true).frame(width: isLong ? 260 : nil, alignment: .leading)
    }
}

/// Shows a text of any length at once, which `Text` can't.
struct LongText: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.textColor = .labelColor
            view.textContainerInset = NSSize(width: 12, height: 12)
            view.setAccessibilityLabel("Exact text")
            scroll.drawsBackground = false
            view.drawsBackground = false
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
    }
}
