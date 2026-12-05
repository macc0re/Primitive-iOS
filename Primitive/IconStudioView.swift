import SwiftUI
import PhotosUI
import ZIPFoundation
import UniformTypeIdentifiers

private enum IconAppearance: String, CaseIterable, Identifiable {
    case light = "Light"
    case dark = "Dark"
    case tinted = "Tinted"

    var id: String { rawValue }
}

private struct IconStudioEntry: Identifiable, Codable {
    let id: UUID
    var appName: String
    var bundleIdentifier: String
    var lightFilename: String?
    var darkFilename: String?
    var tintedFilename: String?

    func filename(for appearance: IconAppearance) -> String? {
        switch appearance {
        case .light: lightFilename
        case .dark: darkFilename
        case .tinted: tintedFilename
        }
    }
}

@MainActor
private final class IconStudioStore: ObservableObject {
    @Published private(set) var entries: [IconStudioEntry] = []

    private let fileManager = FileManager.default
    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("icons.json") }

    init() {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        directory = support.appendingPathComponent("IconStudio", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    func image(for entry: IconStudioEntry, appearance: IconAppearance) -> UIImage? {
        let filename = entry.filename(for: appearance)
            ?? entry.lightFilename
            ?? entry.darkFilename
            ?? entry.tintedFilename
        guard let filename else { return nil }
        let url = directory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func add(appName: String, bundleIdentifier: String, light: Data?, dark: Data?, tinted: Data?) throws {
        let cleanName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBundleID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw IconStudioError.missingName }
        guard Self.isValidBundleIdentifier(cleanBundleID) else { throw IconStudioError.invalidBundleIdentifier }
        guard light != nil || dark != nil || tinted != nil else { throw IconStudioError.missingImage }
        guard !entries.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(cleanBundleID) == .orderedSame }) else {
            throw IconStudioError.duplicateBundleIdentifier
        }

        let id = UUID()
        let lightName = try writeImage(light, id: id, appearance: .light)
        let darkName = try writeImage(dark, id: id, appearance: .dark)
        let tintedName = try writeImage(tinted, id: id, appearance: .tinted)
        let entry = IconStudioEntry(
            id: id,
            appName: cleanName,
            bundleIdentifier: cleanBundleID,
            lightFilename: lightName,
            darkFilename: darkName,
            tintedFilename: tintedName
        )
        entries.append(entry)
        try persist()
    }

    func remove(_ entry: IconStudioEntry) {
        for filename in [entry.lightFilename, entry.darkFilename, entry.tintedFilename].compactMap({ $0 }) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(filename))
        }
        entries.removeAll { $0.id == entry.id }
        try? persist()
    }

    func exportWebClips() throws -> URL {
        guard !entries.isEmpty else { throw IconStudioError.nothingToExport }
        let exportDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("Primitive-IconStudio-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: exportDirectory) }

        var files: [(String, URL)] = []
        for entry in entries {
            for appearance in IconAppearance.allCases {
                guard let filename = entry.filename(for: appearance) else { continue }
                let source = directory.appendingPathComponent(filename)
                guard fileManager.fileExists(atPath: source.path) else { continue }

                let safeBundle = entry.bundleIdentifier.replacingOccurrences(of: ".", with: "_")
                let clipName = "Primitive_\(safeBundle)_\(appearance.rawValue)"
                let clipDirectory = exportDirectory
                    .appendingPathComponent("Library/WebClips/\(clipName).webclip", isDirectory: true)
                try fileManager.createDirectory(at: clipDirectory, withIntermediateDirectories: true)

                let info: [String: Any] = [
                    "ApplicationBundleIdentifier": entry.bundleIdentifier,
                    "Title": "\(entry.appName) (\(appearance.rawValue))",
                    "FullScreen": false
                ]
                let plistURL = clipDirectory.appendingPathComponent("Info.plist")
                let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                try plistData.write(to: plistURL, options: .atomic)

                let iconURL = clipDirectory.appendingPathComponent("icon.png")
                if let image = UIImage(contentsOfFile: source.path), let png = image.pngData() {
                    try png.write(to: iconURL, options: .atomic)
                } else {
                    try fileManager.copyItem(at: source, to: iconURL)
                }
                let base = exportDirectory.path + "/"
                files.append((String(clipDirectory.appendingPathComponent("Info.plist").path.dropFirst(base.count)), plistURL))
                files.append((String(iconURL.path.dropFirst(base.count)), iconURL))
            }
        }

        guard !files.isEmpty else { throw IconStudioError.nothingToExport }
        let archiveURL = fileManager.temporaryDirectory
            .appendingPathComponent("Primitive-IconStudio-WebClips-\(UUID().uuidString).zip")
        guard let archive = Archive(url: archiveURL, accessMode: .create) else {
            throw IconStudioError.archiveCreationFailed
        }
        for (path, fileURL) in files {
            try archive.addEntry(with: path, fileURL: fileURL)
        }
        return archiveURL
    }

    private func writeImage(_ data: Data?, id: UUID, appearance: IconAppearance) throws -> String? {
        guard let data else { return nil }
        guard let image = UIImage(data: data), let png = image.pngData() else {
            throw IconStudioError.invalidImage
        }
        let filename = "\(id.uuidString)-\(appearance.rawValue.lowercased()).png"
        try png.write(to: directory.appendingPathComponent(filename), options: .atomic)
        return filename
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([IconStudioEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded
    }

    private func persist() throws {
        let data = try JSONEncoder().encode(entries)
        try data.write(to: indexURL, options: .atomic)
    }

    private static func isValidBundleIdentifier(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}

private enum IconStudioError: LocalizedError {
    case missingName
    case invalidBundleIdentifier
    case missingImage
    case duplicateBundleIdentifier
    case invalidImage
    case nothingToExport
    case archiveCreationFailed

    var errorDescription: String? {
        switch self {
        case .missingName: "Enter an app name."
        case .invalidBundleIdentifier: "Enter a valid Bundle ID, for example com.example.app."
        case .missingImage: "Choose at least one icon image."
        case .duplicateBundleIdentifier: "An icon entry with this Bundle ID already exists."
        case .invalidImage: "One of the selected files is not a supported image."
        case .nothingToExport: "There are no saved icon images to export."
        case .archiveCreationFailed: "Primitive could not create the Web Clip archive."
        }
    }
}

struct IconStudioView: View {
    @StateObject private var store = IconStudioStore()
    @State private var showingEditor = false
    @State private var selectedAppearance: IconAppearance = .light
    @State private var exportURL: URL?
    @State private var exportError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Custom App Icons", systemImage: "app.dashed")
                        .font(.headline)
                    Text("Import icon artwork, assign it to an app Bundle ID, and save Light, Dark, or Tinted variants.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Export creates Web Clip files. It does not directly replace the original app icons.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .primitiveGlass(in: RoundedRectangle(cornerRadius: 18))

                HStack {
                    Text("Your icons").font(.title2.bold())
                    Spacer()
                    Button {
                        showingEditor = true
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.primitiveBlue)
                }

                if store.entries.isEmpty {
                    ContentUnavailableView(
                        "No icons yet",
                        systemImage: "app.dashed",
                        description: Text("Add an app, enter its Bundle ID, and import one or more icon variants.")
                    )
                    .padding(.top, 24)
                } else {
                    Picker("Appearance", selection: $selectedAppearance) {
                        ForEach(IconAppearance.allCases) { appearance in
                            Text(appearance.rawValue).tag(appearance)
                        }
                    }
                    .pickerStyle(.segmented)

                    ForEach(store.entries) { entry in
                        HStack(spacing: 14) {
                            Group {
                                if let image = store.image(for: entry, appearance: selectedAppearance) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Image(systemName: "app.dashed")
                                        .font(.title)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 62, height: 62)
                            .clipShape(RoundedRectangle(cornerRadius: 14))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.appName).font(.headline)
                                Text(entry.bundleIdentifier)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    ForEach(IconAppearance.allCases) { appearance in
                                        Text(appearance.rawValue)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(entry.filename(for: appearance) == nil ? Color.secondary : Color.primitiveBlue)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            Menu {
                                Button(role: .destructive) {
                                    store.remove(entry)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                                    .padding(8)
                            }
                        }
                        .padding(14)
                        .primitiveGlass(in: RoundedRectangle(cornerRadius: 18))
                    }

                    Button {
                        do {
                            exportURL = try store.exportWebClips()
                            exportError = nil
                        } catch {
                            exportError = error.localizedDescription
                        }
                    } label: {
                        Label("Generate Web Clip ZIP", systemImage: "archivebox")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.primitiveBlue)

                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Share exported ZIP", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                    Text("The ZIP contains Web Clip folders under Library/WebClips. It is an export package for testing, not an installation or system-apply action.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Icon Studio")
        .sheet(isPresented: $showingEditor) {
            NavigationStack {
                IconStudioEditor { name, bundleID, light, dark, tinted in
                    try store.add(appName: name, bundleIdentifier: bundleID, light: light, dark: dark, tinted: tinted)
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .alert("Icon Studio", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }
}

private struct IconStudioEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (String, String, Data?, Data?, Data?) throws -> Void

    @State private var appName = ""
    @State private var bundleIdentifier = ""
    @State private var lightPhoto: PhotosPickerItem?
    @State private var darkPhoto: PhotosPickerItem?
    @State private var tintedPhoto: PhotosPickerItem?
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("App") {
                TextField("App name", text: $appName)
                    .textInputAutocapitalization(.words)
                TextField("Bundle ID (com.example.app)", text: $bundleIdentifier)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Icon Variants") {
                photoPickerRow(title: "Light", subtitle: "Standard appearance", selection: $lightPhoto)
                photoPickerRow(title: "Dark", subtitle: "Dark appearance", selection: $darkPhoto)
                photoPickerRow(title: "Tinted", subtitle: "Tinted appearance", selection: $tintedPhoto)
            }

            Section {
                Text("At least one image is required. You can add the other appearances later by creating another entry after deleting the previous one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("New Icon")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "Saving…" : "Save") { save() }
                    .disabled(isSaving)
            }
        }
        .alert("Could not save icon", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func photoPickerRow(title: String, subtitle: String, selection: Binding<PhotosPickerItem?>) -> some View {
        PhotosPicker(selection: selection, matching: .images, photoLibrary: .shared()) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(selection.wrappedValue == nil ? "Choose" : "Selected")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primitiveBlue)
                Image(systemName: "photo")
                    .foregroundStyle(Color.primitiveBlue)
            }
        }
    }

    private func load(_ item: PhotosPickerItem?) async throws -> Data? {
        guard let item else { return nil }
        return try await item.loadTransferable(type: Data.self)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do {
                let light = try await load(lightPhoto)
                let dark = try await load(darkPhoto)
                let tinted = try await load(tintedPhoto)
                try onSave(appName, bundleIdentifier, light, dark, tinted)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
