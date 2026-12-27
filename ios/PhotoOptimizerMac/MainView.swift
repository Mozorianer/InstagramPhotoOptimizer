import AppKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(Library.self) private var library
    @State private var selection: Set<Photo.ID> = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var columns = NavigationSplitViewVisibility.detailOnly
    @State private var isPicking = false
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif
    @State private var isDropping = false
    @State private var isConfirmingClear = false

    /// The first selected item, or simply the first one.
    private var shown: Photo? { library.photos.first { selection.contains($0.id) } ?? library.photos.first }

    var body: some View {
        let isEmpty = library.photos.isEmpty && library.importing == 0
        NavigationSplitView(columnVisibility: $columns) {
            sidebar.navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 380)
        } detail: {
            VStack(spacing: 0) {
                TargetBar()
                if isEmpty {
                    EmptyDrop(isTargeted: isDropping) { isPicking = true }
                } else {
                    if let shown { DetailView(photo: shown).id(shown.id) } else { ProgressView().frame(maxHeight: .infinity) }
                    ActionBar()
                }
            }
        }
        // The list appears together with the first file.
        .onChange(of: isEmpty) { columns = isEmpty ? .detailOnly : .all }
        .onChange(of: library.photos.map(\.id)) { _, ids in
            if selection.isDisjoint(with: ids) { selection = Set(ids.prefix(1)) }
        }
        .onDrop(of: [.fileURL, .image, .movie], isTargeted: $isDropping) { providers in
            Files.receive(providers) { library.open($0) }
            return true
        }
        .overlay {
            if isDropping { Rectangle().strokeBorder(.tint, lineWidth: 4).ignoresSafeArea().allowsHitTesting(false) }
        }
        .photosPicker(isPresented: $isPicking, selection: $picked, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await library.add(items) }
        }
        .toolbar { toolbar }
        .confirmationDialog("Remove everything?", isPresented: $isConfirmingClear) {
            Button("Remove all", role: .destructive) { library.removeAll() }
        } message: {
            Text("Your original files are not changed.")
        }
        .alert(library.message ?? "", isPresented: Binding(
            get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button("OK", role: .cancel) {}
        }
        #if DEBUG
        .task {
            let screen = ProcessInfo.processInfo.environment["DEMO_SCREEN"]
            if screen == "settings" { openSettings() }
            guard screen == "video" || screen == "save" else { return }
            for _ in 0..<60 where library.isBusy || library.photos.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            selection = Set(library.photos.filter { $0.kind == .video }.map(\.id))
            if screen == "save" { await library.save() }
        }
        #endif
    }

    private var sidebar: some View {
        List(selection: $selection) {
            ForEach(library.photos) { photo in
                PhotoRow(photo: photo)
                    .tag(photo.id)
                    .onDrag { Files.drag(photo.result?.url) }
                    .contextMenu {
                        Button("Rotate") { library.update(photo.id) { $0.turns = ($0.turns + 1) % 4 } }
                        Button("Remove", role: .destructive) { remove([photo.id]) }
                    }
            }
            if library.importing > 0 { ProgressView().controlSize(.small).accessibilityLabel("Loading") }
        }
        .onDeleteCommand { remove(selection) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !library.photos.isEmpty {
                Button { isConfirmingClear = true } label: { Label("Remove all", systemImage: "trash") }.help("Remove all")
            }
            Menu {
                Button("Choose files …") { library.open(Files.choose()) }
                Button("From Photos …") { isPicking = true }
            } label: { Label("Add", systemImage: "plus") }
                .help("Add")
        }
    }

    private func remove(_ ids: Set<Photo.ID>) {
        ids.forEach(library.remove)
        selection.subtract(ids)
    }
}

private struct EmptyDrop: View {
    let isTargeted: Bool
    let pickFromPhotos: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.stack").font(.system(size: 60, weight: .light)).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Drop photos and videos here").font(.title2.bold())
                Text("They are optimized right away, entirely on your Mac. Folders work too.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Choose files …") { library.open(Files.choose()) }.buttonStyle(.borderedProminent)
                Button("From Photos …", action: pickFromPhotos)
            }
            .controlSize(.large)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
        }
        .padding(24)
    }
}

/// Everything about the target in one row: app, format and, only if needed, crop or border.
private struct TargetBar: View {
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var library = library
        let settings = library.settings
        let format = Picker("Format", selection: $library.settings.format) {
            ForEach(settings.platform.formats) { Text($0.label).tag($0) }
        }
        HStack(spacing: 12) {
            Picker("App", selection: Binding(get: { settings.platform }, set: {
                var s = library.settings
                s.platform = $0
                s.normalize()
                library.settings = s
            })) {
                ForEach(Platform.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
            }
            .fixedSize()
            if settings.platform.formats.count > 1 {
                ViewThatFits(in: .horizontal) {
                    format.pickerStyle(.segmented).fixedSize()
                    format.pickerStyle(.menu).fixedSize()
                }
                .layoutPriority(1)
            }
            Spacer(minLength: 0)
            if library.needsFitChoice {
                Picker("Fit", selection: $library.settings.fit) {
                    ForEach(FitMode.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                .fixedSize()
            }
        }
        .labelsHidden()
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct PhotoRow: View {
    let photo: Photo

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if let image = photo.thumbnail {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().opacity(photo.isDone ? 1 : 0.45)
                }
                if photo.error != nil {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if !photo.isDone {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if photo.kind == .video { Image(systemName: "video.fill").imageScale(.small).accessibilityLabel("Video") }
                    Text(verbatim: photo.name).lineLimit(1).truncationMode(.middle)
                }
                Group {
                    if let r = photo.result {
                        Text(verbatim: "\(r.width) × \(r.height) · \(r.bytes.formatted(.byteCount(style: .file)))")
                    } else if let error = photo.error {
                        Text(error)
                    } else if photo.progress > 0 {
                        ProgressView(value: photo.progress)
                    } else {
                        Text("Optimizing …")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer(minLength: 0)
            if photo.isSaved {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Saved")
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ActionBar: View {
    @Environment(Library.self) private var library

    var body: some View {
        let done = library.finished
        HStack(spacing: 12) {
            if library.isBusy {
                let total = library.photos.count + library.importing
                ProgressView(value: Double(library.photos.count - library.pending) + library.photos.reduce(0) { $0 + ($1.isDone ? 0 : $1.progress) },
                             total: Double(max(total, 1))) {
                    Text("\(done.count) of \(total) ready").monospacedDigit()
                }
            } else {
                Label(library.saveFolder.lastPathComponent, systemImage: "folder")
                    .foregroundStyle(.secondary)
                    .help(library.saveFolder.path)
                Spacer()
                ShareLink(items: done.map(\.url)) { Label("Share", systemImage: "square.and.arrow.up") }.disabled(done.isEmpty)
                Menu {
                    Button("Save to another folder …") {
                        if let folder = Files.chooseFolder(startingAt: library.saveFolder) { Task { await library.save(to: folder) } }
                    }
                    Button("Save to Photos") { Task { await library.saveToPhotos(all: true) } }
                } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Save options")
                    .disabled(library.isSaving || done.isEmpty)
                if library.allSaved, !library.savedFiles.isEmpty {
                    Button { NSWorkspace.shared.activateFileViewerSelecting(library.savedFiles) } label: {
                        Label("Show in Finder", systemImage: "magnifyingglass").frame(minWidth: 120)
                    }
                } else {
                    Button { Task { await library.save() } } label: {
                        Label("Save \(done.count)", systemImage: "square.and.arrow.down").frame(minWidth: 120)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(library.isSaving || library.allSaved || done.isEmpty)
                }
            }
        }
        .controlSize(.large)
        .frame(minHeight: 36)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

struct MacSettingsView: View {
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var library = library
        Form {
            Section {
                LabeledContent("Save folder") {
                    Text(verbatim: library.saveFolder.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle)
                    Button("Change …") {
                        if let folder = Files.chooseFolder(startingAt: library.saveFolder) { library.setSaveFolder(folder) }
                    }
                }
                Toggle("Save automatically", isOn: $library.settings.autoSave)
            } footer: {
                Text("Finished files go straight to this folder. Originals are never changed.").foregroundStyle(.secondary)
            }
            Section {
                Toggle("Smaller files", isOn: $library.settings.compact)
                Toggle("Sharpen slightly", isOn: $library.settings.sharpen)
                if #available(macOS 15.0, *) { Toggle("Keep HDR", isOn: $library.settings.keepHDR) }
            } header: {
                Text("Quality")
            } footer: {
                Text("Best quality is the default. Smaller files limits photos to 1.6 MB and halves the data rate of videos. HDR applies to photos; videos are always converted to standard range so that colors look right everywhere.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Keep camera and date", isOn: $library.settings.keepCameraInfo)
                Toggle("Keep location", isOn: $library.settings.keepLocation)
            } header: {
                Text("Privacy")
            } footer: {
                Text("The location is removed unless you turn this on. Everything stays on your Mac.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}
