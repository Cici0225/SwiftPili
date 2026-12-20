import CryptoKit
import Foundation
import Testing
@testable import SwiftPili

@Suite("Client Masquerading & Risk Control")
struct ClientMasqueradingTests {

	private func makeIsolatedDefaults() -> UserDefaults {
		let suite = "ClientMasqueradingTests.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return defaults
	}

	@Test func webHeadersMatchModernChromeAndOmitGlobalOriginOnGET() async throws {
		let headers = BiliAPIClient.defaultWebHeaders
		#expect(headers["User-Agent"]?.contains("Chrome/134.0.0.0") == true)
		#expect(headers["Sec-CH-UA"]?.contains("\"134\"") == true)
		#expect(headers["Sec-CH-UA-Platform"] == "\"macOS\"")
		#expect(headers["Sec-Fetch-Mode"] == "cors")
		#expect(headers["Accept-Language"]?.contains("zh-CN") == true)
		#expect(headers["Origin"] == nil)

		let getEndpoint = BiliEndpoint(path: "/x/test/get", method: .get, params: ["a": "1"], signType: .none)
		let getRequest = try await getEndpoint.buildRequest()
		#expect(getRequest.value(forHTTPHeaderField: "Origin") == nil)

		let postEndpoint = BiliEndpoint(
			path: "/x/test/post",
			method: .post,
			params: ["a": "1"],
			headers: ["Referer": "https://t.bilibili.com/123"]
		)
		#expect(postEndpoint.signType == .none)
		let postRequest = try await postEndpoint.buildRequest()
		#expect(postRequest.value(forHTTPHeaderField: "Origin") == "https://t.bilibili.com")
		let body = String(decoding: postRequest.httpBody ?? Data(), as: UTF8.self)
		#expect(!body.contains("w_rid="))
		#expect(!body.contains("wts="))
	}

	@Test func uploadBoundaryAndMediaHeadersAvoidClientLeaks() {
		let boundary = UploadAPI.webKitFormBoundary()
		#expect(boundary.hasPrefix("----WebKitFormBoundary"))
		#expect(!boundary.localizedCaseInsensitiveContains("SwiftPili"))
		#expect(boundary.count == "----WebKitFormBoundary".count + 16)

		#expect(PlayerBackendLoadConfiguration.biliHeaders["User-Agent"] == BiliAPIClient.defaultUserAgent)
		#expect(PlayerBackendLoadConfiguration.liveHeaders["Referer"] == "https://live.bilibili.com/")
		#expect(PlayerBackendLoadConfiguration.liveHeaders["Origin"] == "https://live.bilibili.com")
		#expect(PlayerBackendLoadConfiguration.liveHeaders["User-Agent"] == BiliAPIClient.defaultUserAgent)
	}

	@Test func buvidManagerGeneratesValidFingerprintArtifactsAndTicketHMAC() {
		let defaults = makeIsolatedDefaults()
		let fixedDate = Date(timeIntervalSince1970: 1_735_000_000)

		let bNut = BuvidManager.resolvedBNut(defaults: defaults, now: fixedDate)
		#expect(bNut != "100")
		#expect(bNut.count >= 10)
		#expect(Int(bNut) != nil)

		let webUUID = BuvidManager.generateWebUUID(now: fixedDate)
		#expect(webUUID.hasSuffix("infoc"))
		#expect(webUUID.count == 36 + 5 + 5)

		let lsid = BuvidManager.generateBLsid(now: fixedDate)
		let parts = lsid.split(separator: "_")
		#expect(parts.count == 2)
		#expect(parts[0].count == 8)

		let appBuvid1 = BuvidManager.getAppBuvid(defaults: defaults)
		let appBuvid2 = BuvidManager.getAppBuvid(defaults: defaults)
		#expect(appBuvid1 == appBuvid2)
		#expect(appBuvid1.hasPrefix("XY"))
		#expect(appBuvid1.count == 37)

		// Verify HMAC-SHA256 matches Bilibili's GenWebTicket specification for key "XgwSnGZ1p"
		let ts = 1_700_000_000
		let expectedMac = HMAC<SHA256>.authenticationCode(
			for: Data("ts\(ts)".utf8),
			using: SymmetricKey(data: Data("XgwSnGZ1p".utf8))
		).map { String(format: "%02x", $0) }.joined()
		#expect(BuvidManager.ticketHexSign(timestamp: ts) == expectedMac)

		// Verify ExClimbWuzhi payload matches macOS Chrome UA (not Linux)
		let payload = BuvidManager.exClimbWuzhiPayload(pngSuffix: "test_suffix")
		let inner = payload["3c43"] as? [String: String]
		#expect(inner?["adca"] == "Mac")
		#expect(inner?["bfe9"] == "test_suffix")
	}

	@Test func wbiSignerAttachesAntiRiskParamsWhenRequestedAndAppSignerEncodesSpecialChars() async throws {
		let defaults = makeIsolatedDefaults()
		let fixedNow = Date(timeIntervalSince1970: 1_735_000_000)
		let navJSON = """
		{"code":0,"data":{"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png","sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}
		"""
		let signer = WBISigner(defaults: defaults, now: { fixedNow }, fetchNavData: { Data(navJSON.utf8) })

		let pure = try await signer.sign(params: ["mid": "123"], includeAntiRiskParams: false)
		#expect(pure["dm_img_list"] == nil)
		#expect(pure["w_rid"] != nil)

		let protected = try await signer.sign(params: ["mid": "123"], includeAntiRiskParams: true)
		#expect(protected["dm_img_list"] == "[]")
		#expect(protected["dm_img_str"]?.isEmpty == false)
		#expect(protected["dm_cover_img_str"]?.isEmpty == false)
		#expect(protected["dm_img_inter"]?.isEmpty == false)
		#expect(protected["w_rid"] != nil)

		let appSigned = try await AppSigner.shared.sign(params: ["q": "a b&c=1"])
		var verify = appSigned
		let rawSign = verify.removeValue(forKey: "sign")
		let sign = try #require(rawSign)
		let expectedDigest = Insecure.MD5.hash(
			data: Data((BiliQueryEncoding.encode(verify) + "b5475a8825547a4fc26c7d518eaaa02e").utf8)
		).map { String(format: "%02x", $0) }.joined()
		#expect(sign == expectedDigest)
	}

	@Test func grpcHeadersIncludeAndroidBuvidTraceIDAndConsistentVersion() {
		let defaults = makeIsolatedDefaults()
		let buvid = BuvidManager.getAppBuvid(defaults: defaults)
		let headers = BiliGRPCTransport.headers(locale: BiliGRPCLocale(language: "zh", region: "CN"), buvid: buvid)
		#expect(headers["buvid"] == buvid)
		#expect(headers["User-Agent"]?.contains("BiliDroid/\(BiliGRPCTransport.appVersion)") == true)
		#expect(headers["x-bili-trace-id"]?.split(separator: ":").count == 4)
		#expect(headers["x-bili-device-bin"]?.isEmpty == false)
		#expect(headers["x-bili-fawkes-req-bin"]?.isEmpty == false)
	}

	@Test func riskControlCircuitBreakerBacksOffExponentiallyAndCoalescesRecovery() async {
		final class ClockBox: @unchecked Sendable {
			var now = Date(timeIntervalSince1970: 1_735_000_000)
		}
		let clock = ClockBox()
		let breaker = BiliRiskControlCircuitBreaker(now: { clock.now })

		#expect(await breaker.cooldownRemaining() == 0)
		#expect(BiliRiskControlCircuitBreaker.isInternalRecoveryPath("/x/frontend/finger/spi"))
		#expect(BiliRiskControlCircuitBreaker.isInternalRecoveryPath("/x/gaia-vgate/v1/register"))
		#expect(!BiliRiskControlCircuitBreaker.isInternalRecoveryPath("/x/space/wbi/acc/info"))

		let hit1 = await breaker.recordRiskControlHit()
		#expect(hit1.cooldown == 2.0)
		#expect(hit1.shouldRecoverFingerprint)
		#expect(await breaker.cooldownRemaining() == 2.0)

		// Second immediate hit doubles cooldown but does NOT trigger duplicate fingerprint recovery
		let hit2 = await breaker.recordRiskControlHit()
		#expect(hit2.cooldown == 4.0)
		#expect(!hit2.shouldRecoverFingerprint)
		await breaker.finishRecovery()

		// Retry-After is respected and clamped
		let hit3 = await breaker.recordRiskControlHit(retryAfter: 12.0)
		#expect(hit3.cooldown == 12.0)

		// After cooldown expires and success is recorded, streak resets
		clock.now = clock.now.addingTimeInterval(35)
		await breaker.recordSuccess()
		#expect(await breaker.cooldownRemaining() == 0)
		let freshHit = await breaker.recordRiskControlHit()
		#expect(freshHit.cooldown == 2.0)
		#expect(freshHit.shouldRecoverFingerprint)
	}

	@Test func gaiaVoucherDetectorExtractsVoucherFromDataAndTopLevel() {
		let dataVoucher = Data(#"{"code":0,"data":{"v_voucher":"voucher_abc_123"}}"#.utf8)
		#expect(BiliGaiaVoucherDetector.extractVoucher(from: dataVoucher) == "voucher_abc_123")

		let topVoucher = Data(#"{"code":-352,"v_voucher":"voucher_top_999"}"#.utf8)
		#expect(BiliGaiaVoucherDetector.extractVoucher(from: topVoucher) == "voucher_top_999")

		let emptyVoucher = Data(#"{"code":0,"data":{"v_voucher":"   "}}"#.utf8)
		#expect(BiliGaiaVoucherDetector.extractVoucher(from: emptyVoucher) == nil)

		let normal = Data(#"{"code":0,"data":{"mid":12345}}"#.utf8)
		#expect(BiliGaiaVoucherDetector.extractVoucher(from: normal) == nil)
	}
}
