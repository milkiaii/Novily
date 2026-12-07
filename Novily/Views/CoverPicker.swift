import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Asks for a novel's cover to be changed. Each request has its own id so asking twice works.
struct CoverRequest: Identifiable {
    let id = UUID()
    let novel: Novel
}

enum CoverImage {
    /// Shrinks a picked image to cover size and re-encodes it as JPEG.
    static func normalized(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 900 / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }
}

struct CoverPickerModifier: ViewModifier {
    @Binding var request: CoverRequest?
    @Environment(\.modelContext) private var context

    @State private var target: Novel?
    @State private var showChoices = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var photoItem: PhotosPickerItem?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) { _, _ in
                guard let request else { return }
                target = request.novel
                showChoices = true
            }
            .confirmationDialog("Change cover", isPresented: $showChoices, titleVisibility: .visible) {
                Button("Photo Library") { present { showPhotos = true } }
                Button("Files") { present { showFiles = true } }
                Button("Use the site's cover") { Task { await resetCover() } }
                Button("Cancel", role: .cancel) {}
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        apply(data)
                    } else {
                        message = "Couldn't read that image."
                    }
                    photoItem = nil
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    apply(data)
                } else {
                    message = "Couldn't read that file."
                }
            }
            .alert("Cover", isPresented: Binding(get: { message != nil },
                                                 set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
    }

    /// Picker sheets need a moment after the dialog closes before they can appear.
    private func present(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: action)
    }

    private func apply(_ data: Data) {
        guard let target, !target.isDeleted, let jpeg = CoverImage.normalized(data) else {
            message = "Couldn't use that image."
            return
        }
        target.coverData = jpeg
        try? context.save()
    }

    private func resetCover() async {
        guard let target, !target.isDeleted else { return }
        if let data = await Scraper.fetchImage(target.coverURL, referer: target.url) {
            target.coverData = data
            try? context.save()
        } else {
            message = "The site's cover couldn't be downloaded."
        }
    }
}

extension View {
    /// Adds the "change cover" flow: choose Photos, Files or the site's own cover.
    func coverPicker(request: Binding<CoverRequest?>) -> some View {
        modifier(CoverPickerModifier(request: request))
    }
}
