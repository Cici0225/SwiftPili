import UIKit

final class CastVolumeController: UIViewController, UIPopoverPresentationControllerDelegate {
    private let readout = UILabel()
    private let slider = UISlider()
    private var remote = 0
    private var draggingVolume = false
    var onPreview: ((Int) -> Void)?
    var onCommit: ((Int) -> Void)?

    init(anchor: UIButton) {
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        modalPresentationStyle = .popover
        preferredContentSize = CGSize(width: 256, height: 94)
        popoverPresentationController?.sourceView = anchor
        popoverPresentationController?.permittedArrowDirections = [.up, .down]
        popoverPresentationController?.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle { .none }
    func adaptivePresentationStyle(for controller: UIPresentationController,
                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        let title = UILabel()
        title.text = String(localized: "Volume")
        title.font = .preferredFont(forTextStyle: .subheadline)
        readout.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        let header = UIStackView(arrangedSubviews: [title, UIView(), readout])
        slider.maximumValue = 100
        slider.tintColor = .biliAccent
        slider.accessibilityLabel = title.text
        slider.addTarget(self, action: #selector(start), for: .touchDown)
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)
        slider.addTarget(self, action: #selector(commit), for: [.touchUpInside, .touchUpOutside])
        slider.addTarget(self, action: #selector(cancel), for: .touchCancel)
        let controls = UIStackView(arrangedSubviews: [step(-5), slider, step(5)])
        controls.spacing = 6
        let stack = UIStackView(arrangedSubviews: [header, controls])
        stack.axis = .vertical
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            controls.heightAnchor.constraint(equalToConstant: 44)
        ])
        update(remote)
    }

    private func step(_ delta: Int) -> UIButton {
        let button = UIButton(type: .system)
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.tintColor = .white
        button.setImage(UIImage(systemName: delta < 0 ? "speaker.minus.fill" : "speaker.plus.fill"), for: .normal)
        button.accessibilityLabel = String(localized: "Volume") + (delta < 0 ? " -5%" : " +5%")
        button.addAction(UIAction { [weak self] _ in
            guard let self, !draggingVolume else { return }
            update(remote + delta)
            onCommit?(remote)
        }, for: .touchUpInside)
        return button
    }

    func update(_ volume: Int) {
        remote = min(100, max(0, volume))
        guard !draggingVolume else { return }
        slider.value = Float(remote)
        display(remote)
    }

    private func display(_ value: Int) {
        readout.text = "\(value)%"
        slider.accessibilityValue = readout.text
        onPreview?(value)
    }

    @objc private func start() { draggingVolume = true }
    @objc private func changed() {
        if draggingVolume { display(Int(slider.value.rounded())) }
        else { commit() } // VoiceOver adjusts the slider without a touch sequence.
    }
    @objc private func commit() {
        draggingVolume = false
        update(Int(slider.value.rounded()))
        onCommit?(remote)
    }
    @objc private func cancel() {
        draggingVolume = false
        update(remote)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancel()
        detach()
    }

    func detach() {
        onPreview = nil
        onCommit = nil
    }
}
