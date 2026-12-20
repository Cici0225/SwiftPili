import Foundation
import UIKit

enum BiliGaiaVoucherDetector {
	private static let marker = Data("\"v_voucher\"".utf8)

	static func extractVoucher(from data: Data) -> String? {
		guard data.range(of: marker) != nil else { return nil }
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
			return nil
		}
		if let top = object["v_voucher"] as? String {
			let trimmed = top.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { return trimmed }
		}
		if let payload = object["data"] as? [String: Any],
		   let nested = payload["v_voucher"] as? String {
			let trimmed = nested.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty { return trimmed }
		}
		return nil
	}
}

@MainActor
final class BiliGaiaVerifier {
	static let shared = BiliGaiaVerifier()

	private struct RegisterEnvelope: Decodable {
		let code: Int
		let message: String?
		let data: RegisterData?

		struct RegisterData: Decodable {
			struct Geetest: Decodable {
				let gt: String
				let challenge: String
			}

			let token: String?
			let geetest: Geetest?
		}
	}

	private struct ValidateEnvelope: Decodable {
		let code: Int
		let message: String?
		let data: ValidateData?

		struct ValidateData: Decodable {
			let isValid: Int?
			let griskID: String?

			enum CodingKeys: String, CodingKey {
				case isValid = "is_valid"
				case griskID = "grisk_id"
			}
		}
	}

	private static let cancelCooldown: TimeInterval = 60
	private var activeTask: Task<String?, Never>?
	private var lastCancelledAt: Date?

	func verify(vVoucher: String) async -> String? {
		if let existing = activeTask {
			return await existing.value
		}
		if let lastCancelledAt, Date().timeIntervalSince(lastCancelledAt) < Self.cancelCooldown {
			return nil
		}
		let task = Task<String?, Never> { @MainActor [weak self] in
			guard let self else { return nil }
			return await self.performVerification(vVoucher: vVoucher)
		}
		activeTask = task
		let result = await task.value
		activeTask = nil
		return result
	}

	private func performVerification(vVoucher: String) async -> String? {
		guard let presenter = Self.topMostPresenter() else {
			PlayerLog.log("[Gaia] Skipping v_voucher verification — no active foreground presenter")
			return nil
		}

		guard let registration = await registerVoucher(vVoucher),
			  let token = registration.token, !token.isEmpty,
			  let geetest = registration.geetest,
			  !geetest.gt.isEmpty, !geetest.challenge.isEmpty else {
			PlayerLog.log("[Gaia] register failed for v_voucher")
			return nil
		}

		guard let validation = await presentCaptcha(
			gt: geetest.gt,
			challenge: geetest.challenge,
			token: token,
			from: presenter
		) else {
			lastCancelledAt = Date()
			PlayerLog.log("[Gaia] User cancelled v_voucher verification")
			return nil
		}

		guard let griskID = await validateCaptcha(validation), !griskID.isEmpty else {
			PlayerLog.log("[Gaia] validate rejected captcha solution")
			return nil
		}

		BuvidManager.setCookie(name: "x-bili-gaia-vtoken", value: griskID)
		await BiliRiskControlCircuitBreaker.shared.recordSuccess()
		PlayerLog.log("[Gaia] v_voucher verified and x-bili-gaia-vtoken stored")
		return griskID
	}

	private func registerVoucher(_ vVoucher: String) async -> RegisterEnvelope.RegisterData? {
		var params: [String: String] = ["v_voucher": vVoucher]
		if let csrf = AuthManager.shared.biliJct, !csrf.isEmpty {
			params["csrf"] = csrf
		}
		do {
			let data = try await BiliAPIClient.shared.requestRaw(
				BiliEndpoint(
					path: "/x/gaia-vgate/v1/register",
					method: .post,
					params: params,
					signType: .none
				)
			)
			let envelope = try JSONDecoder().decode(RegisterEnvelope.self, from: data)
			guard envelope.code == 0 else { return nil }
			return envelope.data
		} catch {
			PlayerLog.log("[Gaia] register error: \(error)")
			return nil
		}
	}

	private func validateCaptcha(_ validation: CaptchaValidation) async -> String? {
		var params: [String: String] = [
			"token": validation.token,
			"challenge": validation.challenge,
			"validate": validation.validate,
			"seccode": validation.seccode,
			"chip": "1",
		]
		if let csrf = AuthManager.shared.biliJct, !csrf.isEmpty {
			params["csrf"] = csrf
		}
		do {
			let data = try await BiliAPIClient.shared.requestRaw(
				BiliEndpoint(
					path: "/x/gaia-vgate/v1/validate",
					method: .post,
					params: params,
					signType: .none
				)
			)
			let envelope = try JSONDecoder().decode(ValidateEnvelope.self, from: data)
			guard envelope.code == 0,
				  envelope.data?.isValid == 1,
				  let griskID = envelope.data?.griskID, !griskID.isEmpty else {
				return nil
			}
			return griskID
		} catch {
			PlayerLog.log("[Gaia] validate error: \(error)")
			return nil
		}
	}

	private func presentCaptcha(
		gt: String,
		challenge: String,
		token: String,
		from presenter: UIViewController
	) async -> CaptchaValidation? {
		await withCheckedContinuation { continuation in
			var finished = false
			let resolve: @MainActor (CaptchaValidation?) -> Void = { value in
				guard !finished else { return }
				finished = true
				continuation.resume(returning: value)
			}

			var navRef: UINavigationController?
			let geetest = GeetestView(gt: gt, challenge: challenge, token: token) { result in
				Task { @MainActor in
					if let nav = navRef, nav.presentingViewController != nil {
						nav.dismiss(animated: true) { resolve(result) }
					} else {
						resolve(result)
					}
				}
			}
			geetest.navigationItem.leftBarButtonItem = UIBarButtonItem(
				systemItem: .cancel,
				primaryAction: UIAction { [weak geetest] _ in
					geetest?.invalidate()
					if let nav = navRef, nav.presentingViewController != nil {
						nav.dismiss(animated: true) { resolve(nil) }
					} else {
						resolve(nil)
					}
				}
			)

			let nav = UINavigationController(rootViewController: geetest)
			navRef = nav
			nav.modalPresentationStyle = .pageSheet
			if let sheet = nav.sheetPresentationController {
				sheet.detents = [.medium(), .large()]
				sheet.prefersGrabberVisible = true
			}
			let dismissBridge = GaiaSheetDismissDelegate {
				geetest.invalidate()
				resolve(nil)
			}
			nav.presentationController?.delegate = dismissBridge
			objc_setAssociatedObject(nav, &GaiaSheetDismissDelegate.key, dismissBridge, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
			presenter.present(nav, animated: true)
		}
	}

	private static func topMostPresenter() -> UIViewController? {
		let scenes = UIApplication.shared.connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.filter { $0.activationState == .foregroundActive }
		let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
			?? scenes.flatMap(\.windows).first
		guard var top = window?.rootViewController else { return nil }
		while let next = top.presentedViewController, !next.isBeingDismissed {
			top = next
		}
		return top
	}
}

@MainActor
private final class GaiaSheetDismissDelegate: NSObject, UIAdaptivePresentationControllerDelegate {
	nonisolated(unsafe) static var key: UInt8 = 0
	private let onDismiss: @MainActor () -> Void

	init(onDismiss: @escaping @MainActor () -> Void) {
		self.onDismiss = onDismiss
	}

	func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
		onDismiss()
	}
}
