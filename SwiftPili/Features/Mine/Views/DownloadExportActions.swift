import UIKit

struct DownloadsFileSave {
    let artifact: ExportArtifact
    let identity: DownloadsIdentity

    func isCurrent(for account: DownloadsIdentity, artifacts: [ExportArtifact], savingID: UUID?) -> Bool {
        identity == account && savingID == nil && artifacts.contains(artifact)
    }
}

struct DownloadsMutation {
    let file: DownloadFileSnapshot
    let redownload: Bool
    let jobID: UUID

    @MainActor
    func settle(resolve: () -> DownloadedVideo?, lockedJob: () -> UUID?,
                cancelAndWait: @MainActor () async -> Void) async -> DownloadedVideo? {
        guard !Task.isCancelled, resolve()?.fileSnapshot == file else { return nil }
        if let current = lockedJob() {
            guard current == jobID else { return nil }
            await cancelAndWait()
        }
        guard !Task.isCancelled, lockedJob() == nil, let latest = resolve(), latest.fileSnapshot == file else { return nil }
        return latest
    }
}

extension DownloadsPageController {
    private var exports: DownloadExportCoordinator { .shared }

    func currentItem(_ file: DownloadFileSnapshot) -> DownloadedVideo? {
        guard acceptsActions, let item = resolveDownload?(file.id), item.fileSnapshot == file else { return nil }
        return item
    }

    func presentExport(_ file: DownloadFileSnapshot) {
        guard canPresentDownloadAction, !exports.hasActiveOperation, let item = currentItem(file) else { return }
        do {
            let source = try exports.source(snapshot: file, title: item.title)
            exportSheet.present(source, file: file, from: self)
        } catch {
            if error as? ExportFailure == .sourceUnavailable {
                onMissing?(file.id)
            }
            show(downloadExportErrorAlert(error.localizedDescription))
        }
    }

    func presentSaveToFiles(_ artifact: ExportArtifact) {
        let save = DownloadsFileSave(artifact: artifact, identity: identity)
        guard canPresentDownloadAction, filePicker == nil,
              save.isCurrent(for: .current, artifacts: exports.artifacts, savingID: exports.savingArtifactID) else { return }
        guard FileManager.default.fileExists(atPath: artifact.fileURL.path) else {
            exports.discard(id: artifact.id)
            show(downloadExportErrorAlert(ExportFailure.invalidOutput.localizedDescription))
            return
        }
        let picker = DownloadExportFilePicker(fileURL: artifact.fileURL) { [weak self] destination in
            guard let self else { return }
            filePicker = nil
            guard destination != nil, !retired,
                  save.isCurrent(for: .current, artifacts: exports.artifacts, savingID: exports.savingArtifactID) else { return }
            exports.completeExternalSave(id: artifact.id)
        }.makeCoordinator()
        filePicker = picker
        picker.present(from: self)
    }

    func confirmDelete(_ file: DownloadFileSnapshot, source: CGRect) {
        guard let item = currentItem(file) else { return }
        show(DownloadsAlerts.confirmation(title: item.title, action: String(localized: "Delete")) { [weak self] in
            self?.requestMutation(file, redownload: false, source: source)
        }, source: source)
    }

    func requestMutation(_ file: DownloadFileSnapshot, redownload: Bool, source: CGRect?) {
        guard let item = currentItem(file) else { return }
        guard exports.sourceIsLocked(downloadID: file.id) else {
            performMutation(item, redownload: redownload)
            return
        }
        guard let jobID = exports.activeJob?.id else { return }
        let request = DownloadsMutation(file: file, redownload: redownload, jobID: jobID)
        let alert = DownloadsAlerts.confirmation(
            title: String(localized: "Cancel export before changing this download?"),
            action: String(localized: "Cancel export and continue"), cancel: String(localized: "Keep export")
        ) { [weak self] in self?.settleMutation(request) }
        afterDownloadAlert { [weak self] in self?.show(alert, source: source) }
    }

    private func settleMutation(_ request: DownloadsMutation) {
        let id = request.file.id
        Task { [weak self, exports] in
            let item = await request.settle(resolve: { self?.currentItem(request.file) }, lockedJob: {
                exports.sourceIsLocked(downloadID: id) ? exports.activeJob?.id : nil
            }, cancelAndWait: { await exports.cancelAndWaitForSource(downloadID: id) })
            guard let self, acceptsActions, let item, !exports.sourceIsLocked(downloadID: id) else { return }
            performMutation(item, redownload: request.redownload)
        }
    }

    private func performMutation(_ item: DownloadedVideo, redownload: Bool) {
        let manager = DownloadManager.shared
        guard redownload else {
            manager.delete(item)
            return
        }
        let aid = item.aid
        let cid = item.cid
        let bvid = item.bvid
        let title = item.title
        let cover = item.coverURL
        let owner = item.ownerName
        let duration = item.durationSeconds
        let quality = item.qualityCode
        let epId = DownloadsView.resolvedBangumiEpId(for: item)
        let ownerMid = item.ownerMid
        let ownerAvatarURL = item.ownerAvatarURL
        let isBangumi = item.isBangumi ?? (item.resolvedIsBangumi ? true : nil)
        let seasonId = item.seasonId
        let seasonTitle = item.seasonTitle
        let partIndex = item.partIndex
        let partTitle = item.partTitle
        let file = item.fileSnapshot
        Task { [weak self] in
            guard let latest = self?.currentItem(file), manager.delete(latest) else { return }
            await manager.startDownload(
                aid: aid,
                cid: cid,
                bvid: bvid,
                title: title,
                coverURL: cover,
                ownerName: owner,
                durationSeconds: duration,
                quality: quality,
                epId: epId,
                ownerMid: ownerMid,
                ownerAvatarURL: ownerAvatarURL,
                isBangumi: isBangumi,
                seasonId: seasonId,
                seasonTitle: seasonTitle,
                partIndex: partIndex,
                partTitle: partTitle
            )
        }
    }
}
