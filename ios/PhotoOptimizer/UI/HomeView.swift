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
            .photosPicker(isPresented: $isPicking, selection: $picked, matching: .images, preferredItemEncoding: .current)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await library.add(items) }
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
            .sheet(item: $opened) { PhotoView(id: $0) }
            .confirmationDialog("Remove all photos?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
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
                    Text("Choose an app above, then pick your photos. They are optimized right away, entirely on your iPhone.")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                Button { isPicking = true } label: {
                    Label("Choose photos", systemImage: "plus").font(.headline).frame(maxWidth: .infinity)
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
                        .accessibilityLabel("Loading photos")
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
                Button { isPicking = true } label: { Label("Add photos", systemImage: "plus") }
            }
        }
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}

/// Step 1: where the photos go, and optionally in which shape.
private struct TargetBar: View {
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var library = library
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Platform.allCases) { platform in
                            Chip(selected: library.settings.platform == platform) {
                                var s = library.settings
                                s.platform = platform
                                s.normalize()
                                library.settings = s
                            } label: {
                                Label(platform.name, systemImage: platform.symbol)
                            }
                            .id(platform)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .onAppear { proxy.scrollTo(library.settings.platform, anchor: .center) }
            }
            if library.settings.platform.formats.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(library.settings.platform.formats) { format in
                            Chip(selected: library.settings.format == format, small: true) {
                                library.settings.format = format
                            } label: { Label(format.label, systemImage: format.symbol) }
                        }
                        if library.needsFitChoice {
                            Divider().frame(height: 20)
                            Menu {
                                Picker("Fit", selection: $library.settings.fit) {
                                    ForEach(FitMode.allCases) { Text($0.label).tag($0) }
                                }
                            } label: {
                                Label(library.settings.fit.label, systemImage: "crop").font(.subheadline).padding(.vertical, 8)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .sensoryFeedback(.selection, trigger: library.settings)
    }
}

private struct Chip<Content: View>: View {
    let selected: Bool
    var small = false
    let action: () -> Void
    @ViewBuilder let label: Content

    var body: some View {
        Button(action: action) {
            label
                .font(small ? .subheadline : .subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(minHeight: small ? 36 : 44)
                .foregroundStyle(selected ? AnyShapeStyle(small ? AnyShapeStyle(.tint) : AnyShapeStyle(.white)) : AnyShapeStyle(.primary))
                .background(selected ? (small ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.tint)) : AnyShapeStyle(.fill.tertiary),
                            in: Capsule())
                .contentShape(Capsule())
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
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(6)
                        .opacity(photo.isDone ? 1 : 0.45)
                }
                if photo.error != nil {
                    Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(.orange)
                } else if !photo.isDone {
                    ProgressView()
                }
            }
            .frame(height: 190)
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
                ProgressView(value: Double(library.photos.count - library.pending), total: Double(max(total, 1))) {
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
                                Label("Save \(done.count) photos", systemImage: "square.and.arrow.down")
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
