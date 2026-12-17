import UIKit

struct ComposeMomentPhoto: Identifiable, Sendable {
    let id = UUID()
    let image: UIImage
    let jpegData: Data
    let width: Double
    let height: Double

    nonisolated init?(_ data: Data) {
        guard let source = UIImage(data: data) else { return nil }
        let w = source.size.width * source.scale
        let h = source.size.height * source.scale
        let longest = max(w, h)
        if longest > 2048 {
            let scale = 2048 / longest
            let size = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                source.draw(in: CGRect(origin: .zero, size: size))
            }
        } else {
            image = source
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
        jpegData = jpeg
        width = max(1, Double(image.size.width * image.scale))
        height = max(1, Double(image.size.height * image.scale))
    }
}

@MainActor
final class ComposeMomentSession {
    static let maxImages = 9
    typealias Post = @MainActor (String, [ComposedPicture]) async -> DynamicsViewModel.MomentPostOutcome
    typealias Upload = @MainActor (Data, String) async throws -> BFSUploadResult

    private let scope: String
    private let defaults: UserDefaults
    private let identityIsCurrent: () -> Bool
    private let upload: Upload
    private var loadID: UUID?
    private(set) var text: String
    private(set) var photos: [ComposeMomentPhoto] = []
    private(set) var status: String? { didSet { onChange?() } }
    var onChange: (() -> Void)?

    var count: Int { text.trimmingCharacters(in: .whitespacesAndNewlines).count }
    var remaining: Int { Self.maxImages - photos.count }
    var isLoading: Bool { loadID != nil }
    var isPosting: Bool { status != nil }
    var hasContent: Bool { count > 0 || !photos.isEmpty }
    var canSubmit: Bool { hasContent && !isLoading && !isPosting }

    convenience init() {
        let generation = AuthManager.shared.sessionGeneration
        let revision = AccountManager.shared.identityRevision
        self.init(scope: MomentDraftStore.accountScope(), defaults: .standard, identityIsCurrent: {
            AuthManager.shared.isLoggedIn && AuthManager.shared.sessionGeneration == generation
                && AccountManager.shared.identityRevision == revision
        }, upload: { try await UploadAPI.uploadImage($0, filename: $1) })
    }

    init(scope: String, defaults: UserDefaults, identityIsCurrent: @escaping () -> Bool, upload: @escaping Upload) {
        self.scope = scope
        self.defaults = defaults
        self.identityIsCurrent = identityIsCurrent
        self.upload = upload
        text = MomentDraftStore.load(accountScope: scope, defaults: defaults)
    }

    func edit(_ value: String) {
        guard text != value else { return }
        text = value
        MomentDraftStore.save(value, accountScope: scope, defaults: defaults)
        onChange?()
    }

    func clear() {
        guard !isPosting else { return }
        loadID = nil
        text = ""
        photos.removeAll()
        MomentDraftStore.clear(accountScope: scope, defaults: defaults)
        onChange?()
    }

    func remove(_ id: UUID) {
        guard !isPosting else { return }
        photos.removeAll { $0.id == id }
        onChange?()
    }

    func loadPhotos(count: Int, read: @MainActor (Int) async -> Data?) async {
        guard !isPosting, !isLoading, remaining > 0, count > 0, !Task.isCancelled else { return }
        let id = UUID()
        loadID = id
        onChange?()
        defer {
            if loadID == id {
                loadID = nil
                onChange?()
            }
        }
        for index in 0..<count {
            guard loadID == id, remaining > 0, !Task.isCancelled else { return }
            guard let data = await read(index) else { continue }
            guard loadID == id, !Task.isCancelled else { return }
            let photo = await Task.detached(priority: .userInitiated) {
                autoreleasepool { ComposeMomentPhoto(data) }
            }.value
            guard loadID == id, !Task.isCancelled else { return }
            if let photo {
                photos.append(photo)
                onChange?()
            }
        }
    }

    func submit(_ post: Post) async -> DynamicsViewModel.MomentPostOutcome {
        guard canSubmit, !Task.isCancelled else { return .cancelled }
        defer { status = nil }
        var pictures: [ComposedPicture] = []
        for (index, photo) in photos.enumerated() {
            guard identityIsCurrent() else { return .failed(BiliError.authRequired.localizedDescription) }
            status = String(format: String(localized: "Uploading photo %lld/%lld..."), index + 1, photos.count)
            do {
                let result = try await upload(photo.jpegData, "moment_\(index + 1).jpg")
                guard !Task.isCancelled else { return .cancelled }
                pictures.append(ComposedPicture(
                    imgSrc: result.imageUrl,
                    width: result.imageWidth ?? photo.width,
                    height: result.imageHeight ?? photo.height
                ))
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      (error as? URLError)?.code != .cancelled,
                      (error as? BiliError)?.isCancellation != true else { return .cancelled }
                return .failed(String(format: String(localized: "Photo upload failed: %@"), error.localizedDescription))
            }
        }

        // The caller also checks the identity captured when the sheet was requested.
        guard identityIsCurrent() else { return .failed(BiliError.authRequired.localizedDescription) }
        status = String(localized: "Publishing...")
        let submittedText = text
        let outcome = await post(submittedText, pictures)
        // A dismissed sheet may finish after a new composer has saved a different draft.
        if case .posted = outcome, submittedText == text,
           MomentDraftStore.load(accountScope: scope, defaults: defaults) == submittedText {
            MomentDraftStore.clear(accountScope: scope, defaults: defaults)
        }
        return outcome
    }
}
