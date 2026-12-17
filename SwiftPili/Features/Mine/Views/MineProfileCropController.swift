import UIKit

struct MineProfileCrop {
    let diameter: CGFloat
    let zoom: CGFloat
    let offset: CGPoint
    let imageSize: CGSize

    init(image: CGSize, viewport: CGSize, zoom: CGFloat, offset: CGPoint) {
        let side = max(200, min(viewport.width, viewport.height) - 48)
        let base = max(side / max(image.width, 1), side / max(image.height, 1))
        let scale = min(max(zoom, 1), 5)
        let size = CGSize(width: image.width * base * scale, height: image.height * base * scale)
        let x = max(0, (size.width - side) / 2)
        let y = max(0, (size.height - side) / 2)
        self.diameter = side
        self.zoom = scale
        self.offset = CGPoint(x: min(max(offset.x, -x), x), y: min(max(offset.y, -y), y))
        self.imageSize = size
    }

    // Both the on-screen circle and the square export use the same centered image transform.
    func imageRect(in target: CGRect) -> CGRect {
        let ratio = target.width / diameter
        return CGRect(x: target.midX + (offset.x - imageSize.width / 2) * ratio,
                      y: target.midY + (offset.y - imageSize.height / 2) * ratio,
                      width: imageSize.width * ratio, height: imageSize.height * ratio)
    }

    @MainActor
    func render(_ image: UIImage) -> UIImage {
        let target = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target.size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(target)
            image.draw(in: imageRect(in: target))
        }
    }

    @MainActor
    static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}

@MainActor
final class MineProfileCropController: UIViewController, UIGestureRecognizerDelegate {
    private let image: UIImage
    private let preview = UIImageView()
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()
    private var zoom: CGFloat = 1
    private var offset = CGPoint.zero
    private var translation = CGPoint.zero
    private var magnification: CGFloat = 1
    private var onChoose: (@MainActor (UIImage) -> Void)?

    init(image: UIImage, onChoose: @escaping @MainActor (UIImage) -> Void) {
        self.image = MineProfileCrop.upright(image)
        self.onChoose = onChoose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Crop Avatar")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Cancel"), style: .plain, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Choose"), style: .done, target: self, action: #selector(choose))
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        view.backgroundColor = .black
        preview.image = image
        view.addSubview(preview)
        shade.fillRule = .evenOdd
        shade.fillColor = UIColor.black.withAlphaComponent(0.62).cgColor
        outline.fillColor = nil
        outline.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
        outline.lineWidth = 1.5
        view.layer.addSublayer(shade)
        view.layer.addSublayer(outline)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(self.pinch(_:)))
        pan.delegate = self
        pinch.delegate = self
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(pinch)
    }

    private var crop: MineProfileCrop {
        MineProfileCrop(image: image.size, viewport: view.safeAreaLayoutGuide.layoutFrame.size,
                        zoom: zoom * magnification,
                        offset: CGPoint(x: offset.x + translation.x, y: offset.y + translation.y))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.safeAreaLayoutGuide.layoutFrame
        let crop = crop
        let circle = CGRect(x: area.midX - crop.diameter / 2, y: area.midY - crop.diameter / 2,
                            width: crop.diameter, height: crop.diameter)
        preview.frame = crop.imageRect(in: circle)
        let path = UIBezierPath(rect: view.bounds)
        let hole = UIBezierPath(ovalIn: circle)
        path.append(hole)
        shade.frame = view.bounds
        shade.path = path.cgPath
        outline.frame = view.bounds
        outline.path = hole.cgPath
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer.view === view
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        translation = gesture.translation(in: view)
        if gesture.state == .ended { offset = crop.offset }
        if gesture.state != .changed && gesture.state != .began { translation = .zero }
        view.setNeedsLayout()
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        magnification = gesture.scale
        if gesture.state == .ended { zoom = crop.zoom }
        if gesture.state != .changed && gesture.state != .began {
            magnification = 1
            if translation == .zero { offset = crop.offset }
        }
        view.setNeedsLayout()
    }

    @objc func cancel() {
        onChoose = nil
        dismiss(animated: true)
    }

    @objc func choose() {
        guard let onChoose else { return }
        self.onChoose = nil
        let result = crop.render(image)
        dismiss(animated: true) { onChoose(result) }
    }
}
