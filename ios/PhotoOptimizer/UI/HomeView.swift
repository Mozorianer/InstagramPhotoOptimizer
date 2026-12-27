import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @State private var picked: [PhotosPickerItem] = []
    @State private var isPicking = false
    @State private var isShowingSettings = false
    @State private var opened: Photo.ID?
    @State private var isConfirmingClear = false

    var body: some View {
        @Bindable var library = library
        NavigationStack {
            Group {
                if library.photos.isEmpty && library.importing == 0 { emptyState } else { grid }
            }
            .safeAreaInset(edge: .top, spacing: 0) { TargetBar() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !library.photos.isEmpty { ActionBar() }
            }
            .navigationTitle("Photo Optimizer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .photosPicker(isPresented: $isPicking, selection: $picked, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await library.add(items) }
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
            .sheet(item: $opened) { PhotoView(id: $0) }
            .confirmationDialog("Remove everything?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("Remove all", role: .destructive) { library.removeAll() }
            } message: {
                Text("Your originals in Photos are not changed.")
            }
            .alert(library.message ?? "", isPresented: Binding(
                get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
        #if DEBUG
        .task {
            switch ProcessInfo.processInfo.environment["DEMO_SCREEN"] {
            case "settings":
                try? await Task.sleep(for: .seconds(1))
                isShowingSettings = true
            case "photo":
                try? await Task.sleep(for: .seconds(2))
                opened = library.photos.first?.id
            case "video":
                for _ in 0..<60 where library.isBusy || library.photos.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
                opened = library.photos.first { $0.kind == .video }?.id
            default: break
            }
        }
        #endif
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "photo.stack")
                    .font(.system(size: 60, weight: .light))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Ready to post in one step").font(.title2.bold())
                    Text("Choose an app above, then pick your photos and videos. They are optimized right away, entirely on your iPhone.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                Button { isPicking = true } label: {
                    Label("Choose photos and videos", systemImage: "plus").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
            .padding(.top, 72)
            .frame(maxWidth: .infinity)
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 12, alignment: .top)], spacing: 16) {
                ForEach(library.photos) { photo in
                    Button { opened = photo.id } label: { PhotoCell(photo: photo) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { library.update(photo.id) { $0.turns = ($0.turns + 1) % 4 } } label: {
                                Label("Rotate", systemImage: "rotate.right")
                            }
                            Button(role: .destructive) { library.remove(photo.id) } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                }
                if library.importing > 0 {
                    RoundedRectangle(cornerRadius: 14).fill(.quaternary).frame(height: 180)
                        .overlay { ProgressView() }
                        .accessibilityLabel("Loading")
                }
            }
            .padding(16)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { isShowingSettings = true } label: { Label("Settings", systemImage: "gearshape") }
        }
        if !library.photos.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { isConfirmingClear = true } label: { Label("Remove all", systemImage: "trash") }
                Button { isPicking = true } label: { Label("Add", systemImage: "plus") }
            }
        }
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}

/// Everything about the target in one row: app, format and, only if needed, crop or border.
private struct TargetBar: View {
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var library = library
        let settings = library.settings
        HStack(spacing: 0) {
            Menu {
                Picker("App", selection: Binding(get: { settings.platform }, set: {
                    var s = library.settings
                    s.platform = $0
                    s.normalize()
                    library.settings = s
                })) {
                    ForEach(Platform.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: settings.platform.symbol)
                    Text(settings.platform.name).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(.tint, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .fixedSize()
            .padding(.leading, 16)
            .accessibilityLabel("App")
            .accessibilityValue(settings.platform.name)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(settings.platform.formats) { format in
                            FormatChip(format: format, selected: settings.format == format) {
                                library.settings.format = format
                            }
                            .id(format)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .onAppear { proxy.scrollTo(settings.format, anchor: .center) }
                .onChange(of: settings.platform) { proxy.scrollTo(library.settings.format, anchor: .center) }
            }

            if library.needsFitChoice {
                Menu {
                    Picker("Fit", selection: $library.settings.fit) {
                        ForEach(FitMode.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                } label: {
                    Image(systemName: settings.fit.symbol)
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(.fill.tertiary, in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, 11)
                .accessibilityLabel("Fit")
                .accessibilityValue(settings.fit.label)
            }
        }
        .padding(.bottom, 4)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .sensoryFeedback(.selection, trigger: library.settings)
    }
}

private struct FormatChip: View {
    let format: OutputFormat
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: format.symbol).imageScale(.small)
                Text(format.label)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .frame(height: 34)
            .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .background(selected ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.fill.quaternary), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PhotoCell: View {
    let photo: Photo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.fill.quaternary)
                if let image = photo.thumbnail {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(6)
                        .opacity(photo.isDone ? 1 : 0.45)
                }
                if photo.error != nil {
                    Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(.orange)
                } else if !photo.isDone {
                    if photo.progress > 0 { ProgressView(value: photo.progress).padding(.horizontal, 28) } else { ProgressView() }
                }
            }
            .frame(height: 190)
            .overlay(alignment: .bottomTrailing) {
                if photo.kind == .video {
                    Label(Duration.seconds(photo.duration).formatted(.time(pattern: .minuteSecond)), systemImage: "video.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(10)
                }
            }
            .overlay(alignment: .topTrailing) {
                if photo.isSaved {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .font(.title3)
                        .padding(8)
                        .accessibilityLabel("Saved")
                }
            }
            Group {
                if let r = photo.result {
                    Text(verbatim: "\(r.width) × \(r.height) · \(r.bytes.formatted(.byteCount(style: .file)))")
                } else if let error = photo.error {
                    Text(error)
                } else {
                    Text("Optimizing …")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Step 2: save or share everything.
private struct ActionBar: View {
    @Environment(Library.self) private var library

    var body: some View {
        let done = library.finished
        Group {
            if library.isBusy {
                let total = library.photos.count + library.importing
                ProgressView(value: Double(library.photos.count - library.pending) + library.photos.reduce(0) { $0 + ($1.isDone ? 0 : $1.progress) },
                             total: Double(max(total, 1))) {
                    Text("\(done.count) of \(total) ready").font(.headline).monospacedDigit()
                }
                .frame(minHeight: 50)
            } else {
                HStack(spacing: 12) {
                    Button { Task { await library.save() } } label: {
                        Group {
                            if library.allSaved {
                                Label("Saved", systemImage: "checkmark")
                            } else {
                                Label("Save \(done.count)", systemImage: "square.and.arrow.down")
                            }
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(library.isSaving || library.allSaved || done.isEmpty)

                    ShareLink(items: done.map(\.url)) {
                        Label("Share", systemImage: "square.and.arrow.up").labelStyle(.iconOnly).font(.headline)
                    }
                    .buttonStyle(.bordered)
                    .disabled(done.isEmpty)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .sensoryFeedback(.success, trigger: library.allSaved) { _, saved in saved }
    }
}
