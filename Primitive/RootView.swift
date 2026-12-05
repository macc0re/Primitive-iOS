import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let primitiveBlue = Color(red: 0.10, green: 0.55, blue: 1.0)
}

extension View {
    @ViewBuilder
    func primitiveGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
    }
}

extension View {
    @ViewBuilder
    func primitiveMinimizableTabBar() -> some View {
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

enum PrimitiveTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case store = "Store"
    case installed = "Installed"
    case settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .store: "shippingbox"
        case .installed: "checkmark.seal"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selection: PrimitiveTab = .home
    @State private var showModuleSheet = false
    @State private var installQueue: [ModuleInfo] = []
    @State private var activeModule: ModuleInfo?
    @State private var uninstallMode = false
    @State private var infoModule: ModuleInfo?
    @State private var installedIDs = Set(UserDefaults.standard.stringArray(forKey: "primitive.installed.module.ids") ?? [])

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    List {
                        ForEach(PrimitiveTab.allCases) { tab in
                            Button { selection = tab } label: {
                                Label(tab.rawValue, systemImage: tab.symbol)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(selection == tab ? Color.primitiveBlue.opacity(0.14) : Color.clear)
                        }
                    }
                    .navigationTitle("Primitive")
                    .listStyle(.sidebar)
                } detail: { detail }
            } else {
                TabView(selection: $selection) {
                    ForEach(PrimitiveTab.allCases) { tab in
                        NavigationStack { page(for: tab) }
                            .tabItem { Label(tab.rawValue, systemImage: tab.symbol) }
                            .tag(tab)
                    }
                }
                .primitiveMinimizableTabBar()
                .toolbarBackground(.automatic, for: .tabBar)
            }
        }
        .tint(Color.primitiveBlue)
        .sheet(isPresented: $showModuleSheet) {
            ModuleInstallSheet(
                queue: $installQueue,
                installedIDs: $installedIDs,
                activeModule: activeModule,
                uninstallMode: uninstallMode,
                onClose: {
                    showModuleSheet = false
                    activeModule = nil
                }
            )
        }
        .sheet(item: $infoModule) { module in
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: module.symbol).font(.system(size: 42)).foregroundStyle(Color.primitiveBlue)
                    Text(module.title).font(.title2.bold())
                    Text(module.detail).foregroundStyle(.secondary)
                    LabeledContent("Package ID", value: module.id)
                    LabeledContent("Status", value: installedIDs.contains(module.id) ? "Installed" : "Not installed")
                    Spacer()
                }
                .padding(24)
                .navigationTitle("Package Info")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium])
        }
    }

    private func queueUninstall(_ module: ModuleInfo) {
        guard installedIDs.contains(module.id) else { return }
        activeModule = nil
        uninstallMode = true
        if !installQueue.contains(where: { $0.id == module.id }) {
            installQueue.append(module)
        }
        showModuleSheet = true
    }

    private func select(_ module: ModuleInfo) {
        if installedIDs.contains(module.id) {
            activeModule = module
            uninstallMode = false
        } else {
            uninstallMode = false
            activeModule = nil
            if !installQueue.contains(where: { $0.id == module.id }) {
                installQueue.append(module)
            }
        }
        showModuleSheet = true
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .home: HomeView(installedIDs: installedIDs, onSelect: select)
        case .store: ModuleListView(title: "Primitive Store", subtitle: "Discover compatible customizations.", modules: ModuleInfo.store, installedIDs: installedIDs, onSelect: select, onInfo: { infoModule = $0 }, onUninstall: queueUninstall)
        case .installed: ModuleListView(title: "Installed", subtitle: "Manage your installed customizations.", modules: ModuleInfo.catalog.filter { installedIDs.contains($0.id) }, installedIDs: installedIDs, onSelect: select, onInfo: { infoModule = $0 }, onUninstall: queueUninstall)
        case .settings: SettingsView()
        }
    }

    @ViewBuilder private func page(for tab: PrimitiveTab) -> some View {
        switch tab {
        case .home: HomeView(installedIDs: installedIDs, onSelect: select)
        case .store: ModuleListView(title: "Primitive Store", subtitle: "Discover compatible customizations.", modules: ModuleInfo.store, installedIDs: installedIDs, onSelect: select, onInfo: { infoModule = $0 }, onUninstall: queueUninstall)
        case .installed: ModuleListView(title: "Installed", subtitle: "Manage your installed customizations.", modules: ModuleInfo.catalog.filter { installedIDs.contains($0.id) }, installedIDs: installedIDs, onSelect: select, onInfo: { infoModule = $0 }, onUninstall: queueUninstall)
        case .settings: SettingsView()
        }
    }
}

struct HomeView: View {
    @State private var appGroupReadWriteStatus = "Not tested"
    let installedIDs: Set<String>
    let onSelect: (ModuleInfo) -> Void
    private let modules = ModuleInfo.catalog
    @AppStorage("primitive.auto.respring.after.apply") private var autoRespring = true
    @AppStorage("primitive.traditional.skip.setup") private var traditionalSkipSetup = true
    @AppStorage("primitive.exploit.selection") private var selectedExploit = "worse_query"
    @State private var activeNotice: HomeActionNotice?
    @State private var isImportingPairingFile = false
    @State private var pairingFileName = PairingRecordStore.storedFileName()
    @State private var pairingStatusMessage: String?
    @StateObject private var pairingController = PairingController.shared
    @StateObject private var vpnMonitor = LocalVPNMonitor()

    private var exploitCompatibility: PrimitiveExploit.Compatibility {
        PrimitiveExploitEngine
            .selectedExploit(from: selectedExploit)
            .readmeCompatibility(for: PrimitiveDeviceProfile.current.operatingSystem)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PRIMITIVE").font(.caption.weight(.bold)).tracking(2).foregroundStyle(.secondary)
                    Text("Make iOS yours.").font(.largeTitle.bold())
                    Text("A unified home for system customization.").font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label("Your device", systemImage: "iphone").font(.headline)
                    HStack {
                        Label("Compatibility check", systemImage: "checkmark.shield")
                        Spacer()
                        Text(exploitCompatibility.title)
                            .foregroundStyle(exploitCompatibility == .listed ? .green : .secondary)
                            .multilineTextAlignment(.trailing)
                    }.font(.subheadline)
                    Text(exploitCompatibility.explanation)
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding().frame(maxWidth: .infinity, alignment: .leading)
                .primitiveGlass(in: RoundedRectangle(cornerRadius: 22))

                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Image(systemName: "info").font(.title3.weight(.medium)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VERSION 0.1.0-DEV")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("TWEAK OPTIONS")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(spacing: 8) {
                        homeActionRow(title: "Apply Tweaks", color: Color.blue.opacity(0.22), foreground: .blue, notice: .apply)
                        homeActionRow(title: "Remove All Tweaks", color: Color.red.opacity(0.20), foreground: .red, notice: .remove)
                    }

                    Divider().overlay(Color.white.opacity(0.12))

                    Toggle("Auto respring after apply", isOn: $autoRespring)
                        .font(.body.weight(.medium))
                        .tint(.green)

                    Divider().overlay(Color.white.opacity(0.12))

                    HStack(spacing: 12) {
                        Text("Traditional Skip Setup")
                            .font(.body.weight(.medium))
                        Button {
                            activeNotice = .skipInfo
                        } label: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Toggle("Traditional Skip Setup", isOn: $traditionalSkipSetup)
                            .labelsHidden()
                            .tint(.green)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))

                Text("Explore modules").font(.title2.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                    ForEach(modules) { module in
                        ModuleCard(module: module, isInstalled: installedIDs.contains(module.id)) {
                            onSelect(module)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    Label("Local Dev VPN", systemImage: "network")
                        .font(.headline)
                    HStack(spacing: 12) {
                        Image(systemName: vpnMonitor.localDevVPNConnected ? "checkmark.circle.fill" : "xmark.circle")
                            .font(.title2)
                            .foregroundStyle(vpnMonitor.localDevVPNConnected ? Color.green : Color.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(vpnMonitor.statusTitle)
                                .font(.subheadline.weight(.semibold))
                            Text(vpnMonitor.statusDetail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Button {
                        vpnMonitor.refresh()
                    } label: {
                        Label("Refresh Status", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.primitiveBlue)
                    Text("Primitive identifies Local Dev VPN by its fixed tunnel address, 10.7.1.1/32. This status is used for later AirLift connectivity, not device pairing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .primitiveGlass(in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 14) {
                    Label("Device Pairing", systemImage: "laptopcomputer.and.iphone")
                        .font(.headline)
                    Text("Pair this iPhone through iOS Developer Mode, or import an existing pairing record.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Image(systemName: pairingFileName == nil ? "doc.badge.questionmark" : "checkmark.shield.fill")
                            .foregroundStyle(pairingFileName == nil ? Color.secondary : Color.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pairingFileName ?? "No pairing file saved")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(pairingFileName == nil ? "Import a .mobiledevicepairing or .plist file." : "Stored in Primitive's protected app storage.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 13))

                    if let pin = pairingController.pairingPIN {
                        Text("PIN: \(pin)")
                            .font(.title2.monospaced().bold())
                            .foregroundStyle(Color.primitiveBlue)
                    }
                    Text(pairingController.pairingStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let pairingStatusMessage {
                        Text(pairingStatusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        isImportingPairingFile = true
                    } label: {
                        Label("Select Pairing File", systemImage: "folder")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.primitiveBlue)

                    Button {
                        Task {
                            do {
                                let savedURL = try await pairingController.startAndStore()
                                pairingFileName = savedURL.lastPathComponent
                                pairingStatusMessage = "Pairing record saved securely."
                            } catch {
                                pairingStatusMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Label(pairingController.isRunning ? "Pairing in Progress" : "Pair This iPhone", systemImage: "link")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.primitiveBlue)
                    .disabled(pairingController.isRunning)

                    Text("When the PIN appears, enter it in Settings → Privacy & Security → Developer Mode → Pair with Primitive. The pairing record is saved automatically after approval.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .primitiveGlass(in: RoundedRectangle(cornerRadius: 20))
            }
            .padding().frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .navigationTitle("Home")
        .task {
            while !Task.isCancelled {
                vpnMonitor.refresh()
                do {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                } catch {
                    break
                }
            }
        }
        .alert(item: $activeNotice) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .fileImporter(
            isPresented: $isImportingPairingFile,
            allowedContentTypes: [.data, .propertyList],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                do {
                    let data = try Data(contentsOf: url)
                    let savedURL = try PairingRecordStore.save(data, originalName: url.lastPathComponent)
                    pairingFileName = savedURL.lastPathComponent
                    pairingStatusMessage = "Pairing file imported and stored with file protection."
                } catch {
                    pairingStatusMessage = "Import failed: \\(error.localizedDescription)"
                }
            case .failure(let error):
                pairingStatusMessage = "Import cancelled or failed: \\(error.localizedDescription)"
            }
        }
    }

    private func homeActionRow(title: String, color: Color, foreground: Color, notice: HomeActionNotice) -> some View {
        HStack(spacing: 12) {
            Button {
                activeNotice = notice
            } label: {
                Text(title)
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .foregroundStyle(foreground)
                    .background(color, in: RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.plain)
            Button {
                activeNotice = notice
            } label: {
                Image(systemName: "info")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 64, height: 62)
                    .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.plain)
        }
    }
}

private enum HomeActionNotice: String, Identifiable {
    case apply, remove, pairing, skipInfo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .apply: "Apply Tweaks"
        case .remove: "Remove All Tweaks"
        case .pairing: "Select Pairing File"
        case .skipInfo: "Traditional Skip Setup"
        }
    }
    var message: String {
        switch self {
        case .apply: "The MobileGestalt engine is not connected yet. This action will be enabled when the engine is implemented."
        case .remove: "Tweak removal is not connected yet. Original-value backups and the restore engine must be implemented first."
        case .pairing: "Pairing-file support is not connected yet. No file has been selected."
        case .skipInfo: "This option stores your preference. Its system behavior will be connected when the exploit engine is integrated."
        }
    }
}

struct ModuleCard: View {
    let module: ModuleInfo
    let isInstalled: Bool
    let onSelect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: module.symbol).font(.title2).foregroundStyle(.tint)
                .frame(width: 42, height: 42)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 13))
            Text(module.title).font(.headline)
            Text(module.detail).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(action: onSelect) {
                    Label(isInstalled ? "Open" : "Install", systemImage: isInstalled ? "arrow.up.right.square" : "arrow.down.circle")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).controlSize(.small).tint(Color.primitiveBlue)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 145, alignment: .leading)
        .padding().primitiveGlass(in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct ModuleInfo: Identifiable, Hashable {
    let title: String
    let detail: String
    let symbol: String
    var id: String {
        switch title {
        case "Passcode Studio", "Passcode Themes": "passcode-studio"
        case "Live Wallpapers", "Wallpapers": "wallpapers"
        case "Utilities", "Device Manager": title.lowercased().replacingOccurrences(of: " ", with: "-")
        default: title.lowercased().replacingOccurrences(of: " ", with: "-")
        }
    }

    static let catalog = [
        ModuleInfo(title: "Gestalt Tweaks", detail: "MobileGestalt customizations", symbol: "slider.horizontal.3"),
        ModuleInfo(title: "Icon Studio", detail: "Icon collections and tools", symbol: "app.dashed"),
        ModuleInfo(title: "Passcode Studio", detail: "Import and preview .passthm themes", symbol: "circle.grid.3x3"),
        ModuleInfo(title: "Live Wallpapers", detail: "Personal wallpaper library", symbol: "livephoto"),
        ModuleInfo(title: "Device Manager", detail: "Compatibility and backups", symbol: "iphone.gen3")
    ]
    static let store = [
        ModuleInfo(title: "Gestalt Tweaks", detail: "Browse MobileGestalt packages.", symbol: "slider.horizontal.3"),
        ModuleInfo(title: "Icon Studio", detail: "Explore icon packs and assets.", symbol: "app.dashed"),
        ModuleInfo(title: "Passcode Themes", detail: "Import and preview .passthm packages.", symbol: "circle.grid.3x3"),
        ModuleInfo(title: "Wallpapers", detail: "Manage wallpaper collections.", symbol: "livephoto"),
        ModuleInfo(title: "Utilities", detail: "Tools compatible with your device.", symbol: "wrench.and.screwdriver")
    ]
}

struct ModuleListView: View {
    let title: String
    let subtitle: String
    let modules: [ModuleInfo]
    let installedIDs: Set<String>
    let onSelect: (ModuleInfo) -> Void
    let onInfo: (ModuleInfo) -> Void
    let onUninstall: (ModuleInfo) -> Void
    @State private var infoModule: ModuleInfo?

    var body: some View {
        List {
            if modules.isEmpty {
                ContentUnavailableView("No modules installed", systemImage: "shippingbox", description: Text("Modules you install will appear here."))
            } else {
                ForEach(modules) { module in
                    HStack(spacing: 12) {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(module.title).font(.headline)
                                Text(module.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: module.symbol).foregroundStyle(.tint)
                        }
                        Spacer(minLength: 8)
                        Button { onSelect(module) } label: {
                            Text(installedIDs.contains(module.id) ? "Open" : "Install")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small).tint(Color.primitiveBlue)
                    }
                    .padding(.vertical, 5)
                    .contextMenu {
                        Button { onInfo(module) } label: {
                            Label("Info", systemImage: "info.circle")
                        }
                        if installedIDs.contains(module.id) {
                            Button(role: .destructive) { onUninstall(module) } label: {
                                Label("Remove from Primitive", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .safeAreaInset(edge: .top) {
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal).padding(.top, 8)
        }
    }
}

struct SettingsView: View {
    @AppStorage("primitive.exploit.selection") private var selectedExploit = "worse_query"
    @State private var appGroupReadWriteStatus = "Not tested"
    @State private var appGroupAvailabilityStatus = "Not checked"
    @State private var cachesDirectoryStatus = "Not checked"
    @StateObject private var vpnMonitor = LocalVPNMonitor()
    @State private var pairingFileName = PairingRecordStore.storedFileName()
    @State private var isImportingPairingFile = false
    @State private var pairingMessage: String?
    @State private var showRemovePairingConfirmation = false
    @StateObject private var pairingController = PairingController.shared
    private let device = PrimitiveDeviceProfile.current

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Group {
                        if let imageURL = device.imageURL {
                            AsyncImage(url: imageURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFit()
                                case .empty, .failure:
                                    Color.clear
                                @unknown default:
                                    Color.clear
                                }
                            }
                        } else {
                            Color.clear
                        }
                    }
                    .frame(
                        width: UIDevice.current.userInterfaceIdiom == .pad ? 190 : 145,
                        height: UIDevice.current.userInterfaceIdiom == .pad ? 210 : 225
                    )
                    .accessibilityLabel(device.marketingName)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(device.marketingName)
                            .font(.headline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        Text(device.identifier)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(device.chip)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("\(device.operatingSystem) (\(device.systemBuild))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
            } header: {
                Text("Device Information")
            }

            Section("Device Pairing") {
                HStack(spacing: 10) {
                    Image(systemName: pairingFileName == nil ? "doc.badge.questionmark" : "checkmark.shield.fill")
                        .foregroundStyle(pairingFileName == nil ? Color.secondary : Color.green)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pairingFileName ?? "No pairing file saved")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(pairingFileName == nil
                             ? "Import a .mobiledevicepairing or .plist file."
                             : "Stored in Primitive's protected app storage.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    Image(systemName: vpnMonitor.localDevVPNConnected ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(vpnMonitor.localDevVPNConnected ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vpnMonitor.statusTitle)
                        Text(vpnMonitor.statusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    vpnMonitor.refresh()
                } label: {
                    Label("Refresh VPN Status", systemImage: "arrow.clockwise")
                }

                if let pin = pairingController.pairingPIN {
                    Text("PIN: \(pin)")
                        .font(.title2.monospaced().bold())
                        .foregroundStyle(Color.primitiveBlue)
                }
                Text(pairingController.pairingStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    Task {
                        do {
                            let savedURL = try await pairingController.startAndStore()
                            pairingFileName = savedURL.lastPathComponent
                            pairingMessage = "Pairing record saved securely."
                        } catch {
                            pairingMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Label(pairingController.isRunning ? "Pairing in Progress" : "Pair This iPhone", systemImage: "link")
                }
                .disabled(pairingController.isRunning)

                Button {
                    isImportingPairingFile = true
                } label: {
                    Label("Import Pairing File", systemImage: "folder")
                }

                if pairingFileName != nil {
                    Button(role: .destructive) {
                        showRemovePairingConfirmation = true
                    } label: {
                        Label("Remove Pairing File", systemImage: "trash")
                    }
                }

                if let pairingMessage {
                    Text(pairingMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Primitive starts the RPPairing host locally. Enter the generated PIN in Settings → Privacy & Security → Developer Mode → Pair with Primitive. The resulting pairing record is saved automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Exploit Settings") {
                Picker("Exploit", selection: $selectedExploit) {
                    ForEach(PrimitiveExploit.allCases) { exploit in
                        Text(exploit.rawValue).tag(exploit.rawValue)
                    }
                }
                .pickerStyle(.menu)

                let preflight = PrimitiveExploitPreflight(
                    exploit: PrimitiveExploitEngine.selectedExploit(from: selectedExploit),
                    device: device
                )

                LabeledContent("Selected PoC", value: preflight.exploit.rawValue)
                LabeledContent("README compatibility", value: preflight.compatibility.title)
                LabeledContent("Device", value: preflight.deviceSummary)
                LabeledContent("OS build", value: preflight.buildSummary)
                LabeledContent("Build verification", value: preflight.buildVerificationStatus)
                LabeledContent("Runtime integration", value: preflight.runtimeStatus)
                LabeledContent("App Group read/write", value: appGroupReadWriteStatus)
                LabeledContent("App Group access", value: appGroupAvailabilityStatus)
                LabeledContent("App Group Caches", value: cachesDirectoryStatus)
                Text("Declared range: \(preflight.exploit.declaredSupport)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(preflight.compatibility.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(preflight.limitations)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Section("Primitive") {
                LabeledContent("Version", value: "0.1.0-dev")
                LabeledContent("Build", value: "Foundation")
            }

            Section("About") {
                LabeledContent("Developer", value: "Mac.Core")
            }
        }
        .navigationTitle("Settings")
        .task {
            appGroupAvailabilityStatus = PrimitiveWorseQueryRuntime.appGroupAvailabilityStatus
            cachesDirectoryStatus = PrimitiveWorseQueryRuntime.cachesDirectoryStatus
            if appGroupReadWriteStatus == "Not tested" {
                appGroupReadWriteStatus = PrimitiveWorseQueryRuntime.verifyAppGroupReadWrite()
            }
            while !Task.isCancelled {
                vpnMonitor.refresh()
                do {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                } catch {
                    break
                }
            }
        }
        .fileImporter(
            isPresented: $isImportingPairingFile,
            allowedContentTypes: [.data, .propertyList],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                do {
                    let data = try Data(contentsOf: url)
                    let savedURL = try PairingRecordStore.save(data, originalName: url.lastPathComponent)
                    pairingFileName = savedURL.lastPathComponent
                    pairingMessage = "Pairing file imported and stored securely."
                } catch {
                    pairingMessage = "Import failed: \(error.localizedDescription)"
                }
            case .failure(let error):
                pairingMessage = "Import cancelled or failed: \(error.localizedDescription)"
            }
        }
        .confirmationDialog(
            "Remove the saved pairing file?",
            isPresented: $showRemovePairingConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Pairing File", role: .destructive) {
                do {
                    try PairingRecordStore.removeStoredFile()
                    pairingFileName = nil
                    pairingMessage = "Pairing file removed."
                } catch {
                    pairingMessage = "Could not remove pairing file: \(error.localizedDescription)"
                }
            }
        }
    }
}
