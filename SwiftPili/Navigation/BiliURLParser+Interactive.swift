import Foundation

extension BiliURLParser {
	enum InteractiveResult: Equatable {
		case native(Route)
		case unsupported(URL)
		case failed(String)
		case cancelled
	}

	private static func isAppCustomScheme(_ scheme: String?) -> Bool {
		guard let lowered = scheme?.lowercased() else { return false }
		return lowered == "bilibili" || lowered == "swiftpili"
	}

	static func handlesContent(_ url: URL) -> Bool {
		if url.scheme?.lowercased() == "bilibili" {
			return true
		}
		if url.scheme?.lowercased() == "swiftpili" {
			return parse(url) != nil
		}
		return BiliLinkHostPolicy.isSupportedScheme(url.scheme)
			&& (BiliLinkHostPolicy.isBilibiliHost(url.host) || BiliLinkHostPolicy.isShortener(url.host))
	}

	static func localResult(_ url: URL) -> InteractiveResult? {
		if isAppCustomScheme(url.scheme) {
			if let inner = unwrappedBrowserURL(from: url) {
				return localResult(inner)
			}
			guard let route = parse(url) else { return .unsupported(url) }
			return .native(route)
		}
		switch BiliLinkResolver.resolve(url: url) {
		case .resolved(let target, _):
			return .native(target.route)
		case .needsRedirect:
			return nil
		case .none:
			guard BiliLinkHostPolicy.isSupportedScheme(url.scheme) else {
				return .unsupported(url)
			}
			return .native(.inAppWeb(BiliLinkSanitizer.sanitize(url)))
		}
	}

	@MainActor
	static func resolveInteractive(_ url: URL) async -> InteractiveResult {
		let redirectTarget = unwrappedBrowserURL(from: url) ?? url
		if let course = CourseCatalog.linkTarget(for: redirectTarget) {
			return await resolveCourse(course, pageURL: redirectTarget)
		}
		if let result = localResult(url) { return result }
		do {
			let final = try await BiliShortLinkTransport.shared.resolvedURL(for: redirectTarget)
			guard !Task.isCancelled else { return .cancelled }
			if let course = CourseCatalog.linkTarget(for: final) {
				return await resolveCourse(course, pageURL: final)
			}
			if isAppCustomScheme(final.scheme) {
				return localResult(final) ?? .unsupported(final)
			}
			guard BiliLinkHostPolicy.isSupportedScheme(final.scheme) else {
				return .unsupported(url)
			}
			return localResult(final) ?? .native(.inAppWeb(BiliLinkSanitizer.sanitize(final)))
		} catch {
			if Task.isCancelled || error.isCancellation { return .cancelled }
			return .failed(error.localizedDescription)
		}
	}

	/// Courses open natively when an episode is playable; otherwise the web page handles purchase.
	@MainActor
	private static func resolveCourse(_ target: CourseCatalog.LinkTarget, pageURL: URL) async -> InteractiveResult {
		do {
			let route = try await CourseCatalog.shared.route(for: target)
			return Task.isCancelled ? .cancelled : .native(route)
		} catch {
			if Task.isCancelled || BiliAPIRetryPolicy.isCancellation(error) { return .cancelled }
			return .unsupported(BiliLinkSanitizer.sanitize(pageURL))
		}
	}
}
