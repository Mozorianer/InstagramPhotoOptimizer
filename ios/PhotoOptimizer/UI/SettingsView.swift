import SwiftUI

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var library = library
        NavigationStack {
            Form {
                Section {
                    Toggle("Save automatically", isOn: $library.settings.autoSave)
                } footer: {
                    Text("Optimized photos go straight to your photo library. Originals are never changed.")
                }
                Section {
                    Toggle("Smaller files", isOn: $library.settings.compact)
                    Toggle("Sharpen slightly", isOn: $library.settings.sharpen)
                    if #available(iOS 18.0, *) { Toggle("Keep HDR", isOn: $library.settings.keepHDR) }
                } header: {
                    Text("Quality")
                } footer: {
                    Text("Best quality is the default. Smaller files limits each photo to 1.6 MB. HDR makes files larger, and apps without HDR support show the normal version.")
                }
                Section {
                    Toggle("Keep camera and date", isOn: $library.settings.keepCameraInfo)
                    Toggle("Keep location", isOn: $library.settings.keepLocation)
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("The location is removed unless you turn this on. All photos stay on your iPhone.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.large])
    }
}
