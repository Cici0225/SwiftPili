import UIKit

struct UserSpacePageMenuState: Equatable {
	let identity: UserSpaceViewModel.LoadIdentity
	let isOwnProfile: Bool
	let locallyBlocked: Bool
	let blocked: Bool
	let blockingBusy: Bool
}

extension UserSpacePageMenuState {
	init(trigger: UserSpaceFeedTrigger, isOwnProfile: Bool) {
		self.init(identity: trigger.identity, isOwnProfile: isOwnProfile,
				  locallyBlocked: trigger.profile.locallyBlocked, blocked: trigger.profile.blocked,
				  blockingBusy: trigger.profile.blockingBusy)
	}
}

@MainActor
final class UserSpacePageMenuButton: ContentActionButton {
	private var menuState: UserSpacePageMenuState?
	private var page: UserSpacePage?
	private var onEditProfile: (() -> Void)?

	func configure(page: UserSpacePage, state: UserSpacePageMenuState,
				   onEditProfile: (() -> Void)? = nil) {
		self.page = page
		self.onEditProfile = onEditProfile
		guard menuState != state else { return }
		menuState = state
		setImage(NavigationButtonStyle.moreImage, for: .normal)
		tintColor = .label
		accessibilityLabel = NavigationButtonStyle.moreLabel
		showsMenuAsPrimaryAction = true

		let share = UIAction(title: ContentActionKind.share.title, image: UIImage(systemName: ContentActionKind.share.symbol())) {
			[weak self] _ in
			guard let self, menuState == state,
				  let url = URL(string: "https://space.bilibili.com/\(state.identity.mid)") else { return }
			presentFromButton(UIActivityViewController(activityItems: [url], applicationActivities: nil))
		}
		let copy = UIAction(title: String(localized: "Copy UID"), image: UIImage(systemName: "doc.on.doc")) {
			[weak self] _ in
			guard self?.menuState == state else { return }
			UIPasteboard.general.string = String(state.identity.mid)
		}
		var primary = [share, copy]
		if state.isOwnProfile {
			let edit = UIAction(title: String(localized: "Edit Profile"),
								image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
				guard self?.menuState == state else { return }
				self?.onEditProfile?()
			}
			primary.insert(edit, at: 0)
		}
		var sections = [UIMenu(options: .displayInline, children: primary)]
		if !state.isOwnProfile {
			let local = UIAction(
				title: state.locallyBlocked ? String(localized: "Unblock Locally") : String(localized: "Locally Block This UP"),
				image: UIImage(systemName: state.locallyBlocked ? "person.crop.circle.badge.checkmark" : "person.slash"),
				attributes: state.locallyBlocked ? [] : .destructive
			) { [weak self] _ in
				guard self?.menuState == state else { return }
				self?.page?.toggleLocalBlock(blocked: !state.locallyBlocked)
			}
			sections.append(UIMenu(title: String(localized: "Local Filter"), options: .displayInline, children: [local]))
			if state.identity.isLoggedIn {
				let mid = state.identity.mid
				// Built on demand so the check mark reflects changes made elsewhere.
				let autoCache = UIDeferredMenuElement.uncached { [weak self] completion in
					let service = AutoCacheService.shared
					let tracking = service.isTracking(mid)
					let name = self?.page?.viewModel.userInfo?.name ?? ""
					completion([UIAction(title: String(localized: "Auto-Cache New Uploads"),
										 image: UIImage(systemName: "arrow.down.circle.dotted"),
										 state: tracking ? .on : .off) { _ in
						service.setTracking(!tracking, mid: mid, name: name)
						if !tracking, !service.isEnabled { service.isEnabled = true }
						AppNoticeCenter.shared.show(
							tracking ? String(localized: "Auto-cache turned off for this creator")
								: String(localized: "New uploads will be cached on Wi-Fi"),
							style: .success
						)
					}])
				}
				sections.append(UIMenu(options: .displayInline, children: [autoCache]))
			}
		}
		if state.identity.isLoggedIn, !state.isOwnProfile {
			var attributes: UIMenuElement.Attributes = state.blocked ? [] : .destructive
			if state.blockingBusy { attributes.insert(.disabled) }
			let account = UIAction(
				title: state.blocked ? String(localized: "Remove from Bilibili Blacklist") : String(localized: "Add to Bilibili Blacklist"),
				image: UIImage(systemName: state.blocked ? "hand.raised.slash" : "hand.raised"),
				attributes: attributes
			) { [weak self] _ in
				guard let self, menuState == state, let current = self.page,
					  current.isCurrent, !state.blockingBusy else { return }
				if state.blocked {
					current.setBlocked(false)
				} else {
					confirmBlock(state)
				}
			}
			sections.append(UIMenu(title: String(localized: "Bilibili Account"), options: .displayInline, children: [account]))
		}
		menu = UIMenu(children: sections)
	}

	private func confirmBlock(_ state: UserSpacePageMenuState) {
		let alert = UIAlertController(
			title: String(localized: "Add this user to your Bilibili blacklist?"),
			message: String(localized: "Adding to your Bilibili account blacklist unfollows them on Bilibili and filters their content across the app."),
			preferredStyle: .actionSheet
		)
		alert.addAction(UIAlertAction(title: String(localized: "Add to Bilibili Blacklist"), style: .destructive) {
			[weak self] _ in
			guard self?.menuState?.identity == state.identity else { return }
			self?.page?.setBlocked(true)
		})
		alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
		presentFromButton(alert)
	}

	private func presentFromButton(_ controller: UIViewController) {
		guard window != nil else { return }
		var responder = next
		while let current = responder {
			if let presenter = current as? UIViewController {
				guard presenter.presentedViewController == nil else { return }
				controller.popoverPresentationController?.sourceView = self
				controller.popoverPresentationController?.sourceRect = bounds
				presenter.present(controller, animated: true)
				return
			}
			responder = current.next
		}
	}
}
