import SwiftUI
import PhotosUI
import AVFoundation

struct PickedPicture: Equatable {
    var data: Data
    var contentType = "image/jpeg"
    var size: CGSize = .zero
}

enum PictureCoder {
    /// Written again as JPEG: smaller, readable everywhere, and without where it was taken.
    static func jpeg(_ data: Data, maxEdge: Int, quality: Double) -> PickedPicture? {
        guard let image = ImageStore.shrink(data, maxEdge), let bytes = image.jpegData(compressionQuality: quality) else { return nil }
        return PickedPicture(data: bytes, size: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale))
    }
    static func photo(_ data: Data, maxEdge: Int = 1600, quality: Double = 0.82) async -> PickedPicture? { await Task.detached { jpeg(data, maxEdge: maxEdge, quality: quality) }.value }
}

/// A menu that takes a picture or picks one, and gives it back ready to keep.
struct PictureMenu<Label: View>: View {
    var maxEdge = 1600
    var quality = 0.82
    var remove: (title: String, run: () -> Void)?
    var unreadable: () -> Void = {}
    var picked: (PickedPicture) -> Void
    @ViewBuilder var label: Label

    @State private var choosing = false
    @State private var taking = false
    @State private var refused = false
    @State private var item: PhotosPickerItem?

    var body: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button(L("wishlist.coverPhoto"), systemImage: "camera") { Task { await openCamera() } }
            }
            Button(L("wishlist.coverImageAction"), systemImage: "photo.on.rectangle") { choosing = true }
            if let remove { Button(remove.title, systemImage: "arrow.uturn.backward", role: .destructive, action: remove.run) }
        } label: { label }
        .photosPicker(isPresented: $choosing, selection: $item, matching: .images)
        .onChange(of: item) { _, chosen in
            guard let chosen else { return }
            item = nil
            Task { if let data = try? await chosen.loadTransferable(type: Data.self) { await take(data) } else { unreadable() } }
        }
        .fullScreenCover(isPresented: $taking) {
            Camera { data in
                taking = false
                guard let data else { return }
                Task { await take(data) }
            }
            .ignoresSafeArea()
        }
        .cameraRefused($refused)
    }

    private func take(_ data: Data) async {
        if let picture = await PictureCoder.photo(data, maxEdge: maxEdge, quality: quality) { picked(picture) } else { unreadable() }
    }
    private func openCamera() async {
        if await AVCaptureDevice.requestAccess(for: .video) { taking = true } else { refused = true }
    }
}

extension View {
    func cameraRefused(_ shown: Binding<Bool>) -> some View {
        alert(L("scan.permission.title"), isPresented: shown) {
            Button(L("scan.permission.settings")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            Button(L("common.cancel"), role: .cancel) {}
        } message: { Text(L("scan.permission.photoBody")) }
    }
}

private struct Camera: UIViewControllerRepresentable {
    var done: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(_ done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
