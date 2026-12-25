import SwiftUI
import WifiCore

struct UniFiView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var route = ConsoleRoute.cloud
    @ViewState private var address = ""
    @ViewState private var key = ""

    var body: some View {
        PageBody {
            switch model.console {
            case .connected: connected
            case .connecting: ProgressView("Connecting…").frame(maxWidth: .infinity, minHeight: 200)
            case .needsTrust(let certificate): trust(certificate)
            case .needsChoice(let consoles): choice(consoles)
            case .off: form(error: nil)
            case .failed(let message): form(error: message)
            }
        }
        .onAppear {
            route = model.consoleRoute
            address = model.consoleAddress
        }
    }

    private func form(error: String?) -> some View {
        Panel {
            PanelHeader(title: "Connect your UniFi console")
            PanelRow {
                HStack(spacing: 8) {
                    routeButton("Through UniFi's cloud", .cloud)
                    routeButton("Directly, on this network", .local)
                }
            }
            Rule()
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("This adds access point names, channels, retries and, on most setups, airtime use to your results.").padding(.bottom, 4)
                    Group {
                        if route == .cloud {
                            Text("1. Sign in at [unifi.ui.com](https://unifi.ui.com/settings/api-keys) with the account that owns the console.")
                            Text("2. Go to Settings > API Keys and create a key. If you can choose, limit it to this console and the Network app.")
                            Text("3. Paste it here. The app finds the console itself.")
                        } else {
                            Text("1. Open your console in a browser and sign in.")
                            Text("2. Go to Settings > Control Plane > Integrations. On some versions, Integrations is in the sidebar.")
                            Text("3. Create an API key and paste it here.")
                        }
                    }
                    .foregroundStyle(.ink2)
                }
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 14) {
                    if route == .local { field("Console address") { TextField("Console address", text: $address, prompt: Text("192.168.1.1").foregroundStyle(.muted)) } }
                    field("API key") { SecureField("API key", text: $key, prompt: Text("")) }
                    if let error { Notice(text: error, symbol: "exclamationmark.triangle", tint: .bad) }
                    HStack(spacing: 8) {
                        Button("Connect") { connect() }.buttonStyle(.consolePrimary).disabled((route == .local && address.isEmpty) || (key.isEmpty && !Keychain.hasKey(route)))
                        if error != nil { Button("Forget Console") { model.disconnectConsole(); key = "" } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            Rule()
            PanelRow {
                Notice(text: "The app can only read: it has no code that sends changes. " + (route == .cloud
                    ? "The key itself may be able to change your console's settings, even if it says Read Only, so treat it like a password. It's kept in your Mac's keychain and sent only to api.ui.com."
                    : "The key itself carries the rights of the admin who made it, so treat it like a password. It's kept in your Mac's keychain."), symbol: "lock")
            }
        }
    }

    private func routeButton(_ title: String, _ value: ConsoleRoute) -> some View {
        Button(title) {
            // A key typed for one must not be sent to the other.
            if route != value { key = "" }
            route = value
        }
        .buttonStyle(ConsoleButtonStyle(isCurrent: route == value))
        .accessibilityAddTraits(route == value ? .isSelected : [])
    }

    private func choice(_ consoles: [CloudConsole]) -> some View {
        Panel {
            PanelHeader(title: "Which console runs this Wi-Fi?")
            PanelRow {
                ForEach(consoles) { console in
                    Button(console.name) { Task { await model.chooseConsole(console.id) } }.buttonStyle(.console)
                }
                Button("Forget Key") { model.disconnectConsole() }.buttonStyle(.consoleLink)
            }
        }
    }

    private func field(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.label).foregroundStyle(.muted).accessibilityHidden(true)
            content().fieldWell()
        }
    }

    private func connect(trusting fingerprint: String? = nil) {
        guard let key = key.isEmpty ? Keychain.read(route) : key else { return }
        Task {
            await model.connect(route, address: address, key: key, trusting: fingerprint)
            if model.console == .connected { self.key = "" }
        }
    }

    private func trust(_ certificate: UntrustedCertificate) -> some View {
        Panel {
            PanelHeader(title: certificate.changed ? "The console's certificate has changed" : "Is this your console?")
            PanelRow {
                Text(certificate.changed
                     ? "This is expected after a reset or some updates. If you did neither, don't continue until you know why."
                     : "UniFi consoles make their own certificate, so your Mac can't vouch for it. This is normal on your home network. Continue only if you're at home and \(address) is your console.")
                    .lineSpacing(3).frame(maxWidth: 560, alignment: .leading)
                Text(certificate.fingerprint).font(.measured).foregroundStyle(.instrument).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Trust This Console") { connect(trusting: certificate.fingerprint) }.buttonStyle(.consolePrimary)
                    Button("Cancel") { model.declineCertificate() }
                }
            }
        }
    }

    @ViewBuilder private var connected: some View {
        HStack(spacing: 8) {
            Label { Text("Connected to \(model.snapshot?.siteName ?? "UniFi")\(!model.isDemo && model.consoleRoute == .cloud ? " through UniFi's cloud" : ""), read-only") } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.good)
            }.font(.heading)
            Spacer()
            Button("Refresh") { Task { await model.refreshConsole() } }.disabled(model.isDemo)
            Button("Disconnect") { model.disconnectConsole() }.disabled(model.isDemo)
        }
        if model.keyCanWrite == true {
            Notice(text: "UniFi says this key can also change settings on your console. This app never does, but anyone who gets the key could.", symbol: "exclamationmark.triangle", tint: .person)
        }
        if let snapshot = model.snapshot {
            if !snapshot.hasExtendedStats {
                Notice(text: "This console doesn't share airtime use or transmit power with API keys, so suggestions that need them are skipped.")
            }
            ForEach(snapshot.accessPoints) { ap in
                Panel {
                    PanelHeader(title: ap.name) {
                        if ap.id == snapshot.thisMacAccessPointID {
                            HStack(spacing: 4) {
                                Label("This Mac" + (snapshot.thisMacSignalAtAP.map { ", heard at \($0.dBm)" } ?? ""), systemImage: "laptopcomputer").foregroundStyle(.instrument)
                                if snapshot.thisMacSignalAtAP != nil { InfoButton(help: MeasureHelp.heardAtAccessPoint) }
                            }
                        }
                        if ap.wirelessUplink == true { Label("Mesh", systemImage: "point.3.connected.trianglepath.dotted").foregroundStyle(.ink2) }
                        if !ap.online { Label("Offline", systemImage: "xmark.octagon.fill").foregroundStyle(.bad) }
                        Text(ap.model ?? "").foregroundStyle(.muted)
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
        ("Power", MeasureHelp.power, { $0.txPowerDBm?.dBm ?? $0.powerMode?.capitalized ?? "–" }),
        ("Devices", MeasureHelp.devices, { $0.clientCount.map(String.init) ?? "–" }),
    ]

    var body: some View {
        if !radios.isEmpty {
            VStack(spacing: 0) {
                row { InfoTitle($0.title, help: $0.help) }.font(.label).foregroundStyle(.muted)
                ForEach(radios, id: \.band) { radio in
                    Rule()
                    row { Text($0.value(radio)).font(.measured).minimumScaleFactor(0.7).accessibilityLabel("\($0.title), \($0.value(radio))") }
                }
            }
            .lineLimit(1)
        }
    }

    private func row(@ViewBuilder _ cell: @escaping ((title: String, help: String, value: (AccessPoint.Radio) -> String)) -> some View) -> some View {
        HStack(spacing: 8) {
            ForEach(Self.columns, id: \.title) { cell($0).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }
}
