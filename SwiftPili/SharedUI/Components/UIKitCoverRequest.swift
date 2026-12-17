import Foundation

extension UIKitCoverPipeline {
    // The download budget can differ from the visible frame. Crop and fill
    // must still use the frame's aspect ratio, not the budget's.
    static func coverRequest(
        urlString: String,
        drawnBox: CGSize,
        requestSize: CGSize?,
        displayMode: CoverDisplayMode,
        requestsServerCrop: Bool,
        headroom: CoverRequestHeadroom,
        scale: CGFloat
    ) -> CoverRequest {
        let drawn = CGSize(width: drawnBox.width.rounded(), height: drawnBox.height.rounded())
        let budget = requestSize.flatMap { usable($0) ? $0 : nil } ?? drawn
        let safeScale = scale.isFinite && scale > 0 ? scale : 1
        let crop = requestsServerCrop && usable(drawn)
        let expand = displayMode == .fill && headroom != .none && !crop
        let whole = CGSize(width: budget.width.rounded(), height: budget.height.rounded())
        guard usable(whole) else {
            return CoverRequest(url: nil, requestBox: .zero, scale: safeScale,
                                displayMode: displayMode, sourceURL: urlString)
        }
        if !expand && (!crop || whole == drawn) {
            return request(urlString: urlString, drawnBox: whole, displayMode: displayMode,
                           requestsServerCrop: crop, scale: safeScale)
        }

        let quantized = ImagePipelinePolicy.quantizedRequestBox(whole)
        let box: CGSize
        if crop {
            let factor = max(1, quantized.width / drawn.width, quantized.height / drawn.height)
            box = CGSize(width: (drawn.width * factor).rounded(), height: (drawn.height * factor).rounded())
        } else {
            box = headroom.box(quantized, drawnBox: drawn)
        }
        let source = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let pixels = CGSize(width: box.width * safeScale, height: box.height * safeScale)
        let url = source.isEmpty ? nil : URL(string: source.biliResized(toPixel: pixels, crop: crop))
        return CoverRequest(url: url, requestBox: box, scale: safeScale, displayMode: displayMode, sourceURL: source)
    }

    private static func usable(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 1 && size.height > 1
    }
}
