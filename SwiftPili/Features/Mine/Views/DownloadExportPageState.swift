import Foundation

struct DownloadExportPageState {
    var filename: String
    private(set) var inventory: ExportMediaInventory?
    var mode: ExportMode = .original
    var codec: ExportVideoCodec = .h264
    var color: ExportColorMode = .sdr
    var resolution: ExportResolution = .source
    var includeAudio = false

    var modes: [ExportMode] {
        guard let inventory else { return [] }
        var result: [ExportMode] = []
        if inventory.canRemuxOriginal { result.append(.original) }
        if !inventory.recipes.isEmpty { result.append(.transcode) }
        if inventory.audioCodec != nil { result.append(.audioOnly) }
        return result
    }

    private var recipes: [ExportRecipe] { inventory?.recipes ?? [] }

    var codecs: [ExportVideoCodec] {
        ExportVideoCodec.allCases.filter { value in recipes.contains { $0.codec == value } }
    }

    var colors: [ExportColorMode] {
        [.sdr, .sourceHDR].filter { value in recipes.contains { $0.codec == codec && $0.color == value } }
    }

    var resolutions: [ExportResolution] {
        ExportResolution.allCases.filter { value in
            recipes.contains(ExportRecipe(codec: codec, resolution: value, color: color))
        }
    }

    mutating func prepare(_ inventory: ExportMediaInventory) {
        self.inventory = inventory
        mode = modes.first ?? .transcode
        includeAudio = inventory.audioCodec != nil
        if let recipe = inventory.recipes.first {
            codec = recipe.codec
            color = recipe.color
            resolution = recipe.resolution
        }
    }

    mutating func reconcileRecipe() {
        let available = recipes.filter { $0.codec == codec }
        if !colors.contains(color), let first = available.first { color = first.color }
        if !resolutions.contains(resolution), let first = available.first(where: { $0.color == color }) {
            resolution = first.resolution
        }
    }

    var options: ExportOptions? {
        guard modes.contains(mode), mode != .transcode || resolutions.contains(resolution) else { return nil }
        let options = ExportOptions(
            filename: filename, mode: mode, codec: codec, resolution: resolution, color: color,
            includeAudio: inventory?.audioCodec != nil && (mode != .transcode || includeAudio)
        )
        guard (try? options.validate()) != nil else { return nil }
        return options
    }
}

// The coordinator owns execution. Keep just the last submitted input for the matching failed job.
@MainActor
final class DownloadExportPageSession {
    static let shared = DownloadExportPageSession(exports: .shared)
    let exports: DownloadExportCoordinator
    private var submission: (id: UUID, source: DownloadExportSource, options: ExportOptions)?

    init(exports: DownloadExportCoordinator) { self.exports = exports }

    func start(source: DownloadExportSource, options: ExportOptions) async throws {
        try await exports.start(source: source, options: options)
        if let job = exports.activeJob { submission = (job.id, source, options) }
    }

    func canRetry(_ id: UUID) -> Bool {
        guard !exports.hasActiveOperation, let job = exports.activeJob, job.id == id,
              job.state == .failed || job.state == .cancelled else { return false }
        return submission?.id == id
    }

    func retry(_ id: UUID) async throws {
        guard canRetry(id), let submission else { return }
        try await start(source: submission.source, options: submission.options)
    }
}

struct DownloadExportJobStatus: Equatable {
    var job: ExportJobView
    let active: Bool

    var progress: Double? {
        guard active, let value = job.progress, value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }

    var error: String? {
        guard let message = job.error, !message.isEmpty else { return nil }
        if job.state == .cancelled, message == ExportFailure.cancelled.errorDescription { return nil }
        return message
    }
}
