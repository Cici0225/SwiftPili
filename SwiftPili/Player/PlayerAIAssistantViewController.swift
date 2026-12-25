import UIKit

/// Fullscreen-more AI video assistant. Answers are assembled locally from
/// the conclusion summary/outline and the currently loaded subtitles —
/// no LLM is called, and the panel says so explicitly.
@MainActor
final class PlayerAIAssistantViewController: UIViewController, UITextFieldDelegate {
	var onClose: (() -> Void)?

	private weak var player: PlayerViewModel?
	private var conclusion: VideoConclusionResponse.ModelResult?
	private var loadTask: Task<Void, Never>?
	private var seekTargets: [(title: String, time: TimeInterval)] = []

	private let statusLabel = UILabel()
	private let answerView = UITextView()
	private let inputField = UITextField()
	private let seekStack = UIStackView()

	private static let presets = [
		"这个视频讲了什么？",
		"有哪些关键段落？",
		"当前位置在讲什么？",
		"用要点总结一下",
	]

	init(player: PlayerViewModel) {
		self.player = player
		super.init(nibName: nil, bundle: nil)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	override func viewDidLoad() {
		super.viewDidLoad()
		title = "AI视频助手"
		navigationItem.largeTitleDisplayMode = .never
		navigationItem.rightBarButtonItem = UIBarButtonItem(
			barButtonSystemItem: .close, target: self, action: #selector(close))
		view.backgroundColor = .systemBackground

		statusLabel.font = .preferredFont(forTextStyle: .footnote)
		statusLabel.textColor = .secondaryLabel
		statusLabel.numberOfLines = 0
		statusLabel.text = "本地拼答：基于 AI 总结 / 大纲 / 当前字幕整理，未调用大模型，内容以原视频为准。"

		let presetStack = UIStackView()
		presetStack.axis = .vertical
		presetStack.spacing = 8
		for preset in Self.presets {
			var config = UIButton.Configuration.tinted()
			config.title = preset
			config.cornerStyle = .capsule
			let button = UIButton(configuration: config)
			button.contentHorizontalAlignment = .leading
			button.addAction(UIAction { [weak self] _ in self?.ask(preset) }, for: .touchUpInside)
			presetStack.addArrangedSubview(button)
		}

		answerView.isEditable = false
		answerView.font = .preferredFont(forTextStyle: .body)
		answerView.backgroundColor = .secondarySystemBackground
		answerView.layer.cornerRadius = 12
		answerView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
		answerView.text = "正在加载总结与大纲…"

		seekStack.axis = .vertical
		seekStack.spacing = 6

		inputField.placeholder = "输入问题，例如：讲到价格了吗？"
		inputField.borderStyle = .roundedRect
		inputField.returnKeyType = .send
		inputField.delegate = self
		let send = UIButton(type: .system)
		send.setTitle("提问", for: .normal)
		send.addAction(UIAction { [weak self] _ in self?.submitInput() }, for: .touchUpInside)
		let inputRow = UIStackView(arrangedSubviews: [inputField, send])
		inputRow.spacing = 8
		inputField.setContentHuggingPriority(.defaultLow, for: .horizontal)

		let stack = UIStackView(arrangedSubviews: [statusLabel, presetStack, answerView, seekStack, inputRow])
		stack.axis = .vertical
		stack.spacing = 12
		stack.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(stack)
		let guide = view.safeAreaLayoutGuide
		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 16),
			stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
			stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
			stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16),
			answerView.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
		])

		loadConclusion()
	}

	override func viewDidDisappear(_ animated: Bool) {
		super.viewDidDisappear(animated)
		if isBeingDismissed { loadTask?.cancel() }
	}

	@objc private func close() { onClose?() }

	func textFieldShouldReturn(_ textField: UITextField) -> Bool {
		submitInput()
		return true
	}

	private func submitInput() {
		let question = inputField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		guard !question.isEmpty else { return }
		inputField.text = ""
		inputField.resignFirstResponder()
		ask(question)
	}

	// MARK: - Data

	private func loadConclusion() {
		guard let player, let bvid = player.currentBvid, let cid = player.currentCid else {
			answerView.text = "当前视频信息不完整，只能基于已加载字幕回答。"
			return
		}
		if let cached = VideoAISummaryStore.shared.summary(bvid: bvid, cid: cid) {
			conclusion = cached
			answerView.text = "已加载总结与大纲，点上方问题或直接提问。"
			return
		}
		guard PlayerPlaybackPreferences.aiVideoSummaryEnabled else {
			answerView.text = "AI 视频总结已在设置中关闭，只能基于已加载字幕回答。"
			return
		}
		loadTask = Task { @MainActor [weak self] in
			guard let self, let player = self.player else { return }
			var upMid = 0
			if let aid = player.currentAid {
				upMid = (try? await VideoAPI.getVideoInfo(id: .aid(aid)))?.owner.mid ?? 0
			}
			guard !Task.isCancelled else { return }
			if upMid > 0 {
				self.conclusion = await VideoAISummaryStore.shared.load(bvid: bvid, cid: cid, upMid: upMid)
			}
			guard !Task.isCancelled else { return }
			self.answerView.text = self.conclusion == nil
				? "这个视频暂无 AI 总结/大纲，只能基于已加载字幕回答。"
				: "已加载总结与大纲，点上方问题或直接提问。"
		}
	}

	// MARK: - Local answering

	private func ask(_ question: String) {
		let answer = Self.answer(
			question: question,
			conclusion: conclusion,
			cues: player?.subtitleCues ?? [],
			currentTime: player?.displayTime ?? 0,
			artist: player?.nowPlayingMeta?.artist
		)
		answerView.text = "问：\(question)\n\n\(answer.text)"
		answerView.setContentOffset(.zero, animated: false)
		seekTargets = answer.seekTargets
		rebuildSeekButtons()
	}

	private func rebuildSeekButtons() {
		for view in seekStack.arrangedSubviews {
			seekStack.removeArrangedSubview(view)
			view.removeFromSuperview()
		}
		for target in seekTargets.prefix(3) {
			var config = UIButton.Configuration.tinted()
			config.title = "跳转 \(Self.timestamp(target.time)) \(target.title)"
			config.cornerStyle = .capsule
			let button = UIButton(configuration: config)
			button.contentHorizontalAlignment = .leading
			let time = target.time
			button.addAction(UIAction { [weak self] _ in
				self?.player?.seek(to: time)
			}, for: .touchUpInside)
			seekStack.addArrangedSubview(button)
		}
	}

	static func timestamp(_ seconds: TimeInterval) -> String {
		let total = max(0, Int(seconds.rounded()))
		return String(format: "%d:%02d", total / 60, total % 60)
	}

	struct Answer {
		var text: String
		var seekTargets: [(title: String, time: TimeInterval)] = []
	}

	static func answer(
		question: String,
		conclusion: VideoConclusionResponse.ModelResult?,
		cues: [PlayerViewModel.SubtitleCue],
		currentTime: TimeInterval,
		artist: String?
	) -> Answer {
		let disclaimer = "\n\n（本地拼答：基于总结/大纲/字幕可用信息整理，未调用大模型。）"
		let summary = conclusion?.trimmedSummary ?? ""
		let outline = conclusion?.outline ?? []

		if question.contains("讲了什么") || question.contains("概括") || question.contains("主要内容") {
			if !summary.isEmpty {
				return Answer(text: summary + disclaimer,
							  seekTargets: outline.prefix(3).map { ($0.title, $0.timestamp) })
			}
			return Answer(text: subtitleDigest(cues) + disclaimer)
		}
		if question.contains("段落") || question.contains("大纲") || question.contains("章节")
			|| question.contains("要点") || question.contains("总结") {
			guard !outline.isEmpty else {
				return Answer(text: (summary.isEmpty ? subtitleDigest(cues) : summary) + disclaimer)
			}
			var lines: [String] = []
			for section in outline {
				lines.append("• \(timestamp(section.timestamp)) \(section.title)")
				for part in section.partOutline {
					lines.append("  - \(timestamp(part.timestamp)) \(part.content)")
				}
			}
			return Answer(text: lines.joined(separator: "\n") + disclaimer,
						  seekTargets: outline.prefix(3).map { ($0.title, $0.timestamp) })
		}
		if question.contains("当前") || question.contains("现在") || question.contains("这里") {
			var lines: [String] = []
			var targets: [(String, TimeInterval)] = []
			if let position = conclusion?.activeOutlinePosition(at: currentTime),
			   outline.indices.contains(position.sectionIndex) {
				let section = outline[position.sectionIndex]
				lines.append("当前段落（\(timestamp(section.timestamp))）：\(section.title)")
				targets.append((section.title, section.timestamp))
				if let partIndex = position.partIndex, section.partOutline.indices.contains(partIndex) {
					let part = section.partOutline[partIndex]
					lines.append("当前小节（\(timestamp(part.timestamp))）：\(part.content)")
				}
			}
			let nearby = cues.filter { abs($0.from - currentTime) <= 30 }
				.sorted { abs($0.from - currentTime) < abs($1.from - currentTime) }
				.prefix(5)
				.sorted { $0.from < $1.from }
			if !nearby.isEmpty {
				lines.append("附近字幕：")
				lines.append(contentsOf: nearby.map { "\(timestamp($0.from)) \($0.content)" })
			}
			if lines.isEmpty {
				lines.append("当前位置附近没有可用的大纲或字幕信息。")
			}
			return Answer(text: lines.joined(separator: "\n") + disclaimer, seekTargets: targets)
		}
		if question.contains("谁") || question.contains("作者") || question.contains("UP") {
			if let artist, !artist.isEmpty {
				return Answer(text: "UP主：\(artist)" + disclaimer)
			}
		}

		// Free-form retrieval over outline + subtitles.
		let terms = searchTerms(from: question)
		guard !terms.isEmpty else {
			return Answer(text: "问题太短，换个问法试试。" + disclaimer)
		}
		var hits: [(score: Int, time: TimeInterval, text: String)] = []
		for section in outline {
			let score = matchScore(terms, in: section.title)
			if score > 0 { hits.append((score + 2, section.timestamp, "段落：\(section.title)")) }
			for part in section.partOutline {
				let partScore = matchScore(terms, in: part.content)
				if partScore > 0 { hits.append((partScore + 1, part.timestamp, part.content)) }
			}
		}
		for cue in cues {
			let score = matchScore(terms, in: cue.content)
			if score > 0 { hits.append((score, cue.from, "字幕：\(cue.content)")) }
		}
		let summaryScore = matchScore(terms, in: summary)
		guard !hits.isEmpty || summaryScore > 0 else {
			return Answer(
				text: "在总结、大纲和已加载字幕里没找到与「\(question)」相关的内容。"
					+ (summary.isEmpty ? "" : "\n\n视频总结：\(summary)") + disclaimer)
		}
		let top = hits.sorted { $0.score > $1.score }.prefix(6)
			.sorted { $0.time < $1.time }
		var lines = top.map { "• \(timestamp($0.time)) \($0.text)" }
		if summaryScore > 0, !summary.isEmpty {
			lines.append("\n相关总结：\(summary)")
		}
		return Answer(text: lines.joined(separator: "\n") + disclaimer,
					  seekTargets: top.prefix(3).map { (String($0.text.prefix(24)), $0.time) })
	}

	private static func subtitleDigest(_ cues: [PlayerViewModel.SubtitleCue]) -> String {
		guard !cues.isEmpty else {
			return "暂无总结/大纲，也没有已加载字幕（可先开启字幕再问）。"
		}
		let step = max(1, cues.count / 8)
		let sampled = stride(from: 0, to: cues.count, by: step).prefix(8).map { cues[$0] }
		return "暂无总结，以下是字幕抽样：\n"
			+ sampled.map { "• \(timestamp($0.from)) \($0.content)" }.joined(separator: "\n")
	}

	/// CJK bigrams + latin words, minus question filler.
	static func searchTerms(from question: String) -> [String] {
		let filler: Set<String> = ["什么", "怎么", "为什么", "是否", "有没有", "讲到", "提到", "视频", "这个", "请问"]
		var terms: [String] = []
		var cjkRun: [Character] = []
		var latinRun = ""
		func flushCJK() {
			if cjkRun.count == 1 {
				terms.append(String(cjkRun[0]))
			} else if cjkRun.count > 1 {
				for index in 0 ..< cjkRun.count - 1 {
					terms.append(String([cjkRun[index], cjkRun[index + 1]]))
				}
			}
			cjkRun = []
		}
		func flushLatin() {
			if latinRun.count >= 2 { terms.append(latinRun.lowercased()) }
			latinRun = ""
		}
		for character in question {
			if character.isLetter, character.unicodeScalars.allSatisfy({ $0.value < 128 }) {
				flushCJK()
				latinRun.append(character)
			} else if character.isLetter {
				flushLatin()
				cjkRun.append(character)
			} else {
				flushCJK()
				flushLatin()
			}
		}
		flushCJK()
		flushLatin()
		return Array(Set(terms)).filter { !filler.contains($0) }
	}

	private static func matchScore(_ terms: [String], in text: String) -> Int {
		guard !text.isEmpty else { return 0 }
		let haystack = text.lowercased()
		return terms.reduce(0) { $0 + (haystack.contains($1) ? 1 : 0) }
	}
}
