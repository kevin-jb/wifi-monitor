import SwiftUI
import WifiCore

struct UniFiView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var address = ""
    @ViewState private var key = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch model.console {
                case .connected: connected
                case .connecting: ProgressView("Connecting…").frame(maxWidth: .infinity, minHeight: 200)
                case .needsTrust(let certificate): trust(certificate)
                case .off: form(error: nil)
                case .failed(let message): form(error: message)
                }
            }
            .padding(20)
        }
        .onAppear { address = model.consoleAddress }
    }

    private func form(error: String?) -> some View {
        Card {
            Text("Connect your UniFi console").font(.headline)
            Text("This adds access point names, channels, retries and, on most setups, airtime use to your results.")
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Open your console in a browser and sign in.")
                Text("2. Go to Settings > Control Plane > Integrations. On some versions, Integrations is in the sidebar.")
                Text("3. Create an API key and paste it here.")
            }
            .foregroundStyle(.secondary)
            Form {
                TextField("Console address", text: $address, prompt: Text("192.168.1.1"))
                SecureField("API key", text: $key)
            }
            if let error { Notice(text: error, symbol: "exclamationmark.triangle") }
            HStack {
                Button("Connect") { connect() }.buttonStyle(.borderedProminent).disabled(address.isEmpty || (key.isEmpty && Keychain.read() == nil))
                if error != nil { Button("Forget Console") { model.disconnectConsole(); key = "" } }
            }
            Notice(text: "The app can only read: it has no code that sends changes. The key itself carries the rights of the admin who made it, so treat it like a password. It's kept in your Mac's keychain.", symbol: "lock")
        }
    }

    private func connect(trusting fingerprint: String? = nil) {
        guard let key = key.isEmpty ? Keychain.read() : key else { return }
        Task {
            await model.connect(address: address, key: key, trusting: fingerprint)
            if model.console == .connected { self.key = "" }
        }
    }

    private func trust(_ certificate: UntrustedCertificate) -> some View {
        Card {
            Label(certificate.changed ? "The console's certificate has changed" : "Is this your console?", systemImage: "lock.trianglebadge.exclamationmark")
                .font(.headline)
            Text(certificate.changed
                 ? "This is expected after a reset or some updates. If you did neither, don't continue until you know why."
                 : "UniFi consoles make their own certificate, so your Mac can't vouch for it. This is normal on your home network. Continue only if you're at home and \(address) is your console.")
            Text(certificate.fingerprint).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
            HStack {
                Button("Trust This Console") { connect(trusting: certificate.fingerprint) }.buttonStyle(.borderedProminent)
                Button("Cancel") { model.declineCertificate() }
            }
        }
    }

    @ViewBuilder private var connected: some View {
        HStack {
            Label { Text("Connected to \(model.snapshot?.siteName ?? "UniFi"), read-only") } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.statusGood)
            }.font(.headline)
            Spacer()
            Button("Refresh") { Task { await model.refreshConsole() } }.disabled(model.isDemo)
            Button("Disconnect") { model.disconnectConsole() }.disabled(model.isDemo)
        }
        if let snapshot = model.snapshot {
            if !snapshot.hasExtendedStats {
                Notice(text: "This console doesn't share airtime use or transmit power with API keys, so suggestions that need them are skipped.")
            }
            ForEach(snapshot.accessPoints) { ap in
                Card {
                    HStack {
                        Text(ap.name).font(.headline)
                        Text(ap.model ?? "").foregroundStyle(.secondary)
                        Spacer()
                        if ap.id == snapshot.thisMacAccessPointID {
                            Label("This Mac" + (snapshot.thisMacSignalAtAP.map { ", heard at \($0.dBm)" } ?? ""), systemImage: "laptopcomputer")
                            if snapshot.thisMacSignalAtAP != nil { InfoButton(help: MeasureHelp.heardAtAccessPoint) }
                        }
                        if ap.wirelessUplink == true { Label("Mesh", systemImage: "point.3.connected.trianglepath.dotted") }
                        if !ap.online { Label("Offline", systemImage: "xmark.octagon.fill").foregroundStyle(Color.statusCritical) }
                    }
                    RadioTable(radios: ap.radios)
                }
            }
        }
    }
}

/// One row per radio, under a single row of explained titles.
private struct RadioTable: View {
    var radios: [AccessPoint.Radio]

    private static let columns: [(title: String, help: String, value: (AccessPoint.Radio) -> String)] = [
        ("Band", MeasureHelp.band, { $0.band.rawValue }),
        ("Channel", MeasureHelp.radioChannel, { $0.channel.map(String.init) ?? "–" }),
        ("Width", MeasureHelp.width, { $0.widthMHz.map { "\($0) MHz" } ?? "–" }),
        ("Airtime", MeasureHelp.airtime, { format($0.utilizationPercent, "%") }),
        ("Retries", MeasureHelp.retries, { format($0.retriesPercent, "%") }),
        ("Power", MeasureHelp.power, { $0.txPowerDBm?.dBm ?? "–" }),
        ("Devices", MeasureHelp.devices, { $0.clientCount.map(String.init) ?? "–" }),
    ]

    var body: some View {
        if !radios.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    ForEach(Self.columns, id: \.title) { column in
                        InfoTitle(column.title, help: column.help).font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ForEach(radios, id: \.band) { radio in
                    GridRow {
                        ForEach(Self.columns, id: \.title) { column in
                            Text(column.value(radio)).font(.title3.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                                .accessibilityLabel("\(column.title), \(column.value(radio))")
                        }
                    }
                }
            }
        }
    }
}
