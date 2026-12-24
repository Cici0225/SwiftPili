import Foundation
import Testing
@testable import SwiftPili

@Suite("CDN host policy UPOS rewrite eligibility")
struct CDNHostPolicyTests {
	@Test("Standard upgcxcode path with complete uparams may rewrite to a mirror")
	func standardPathCompleteUparams() throws {
		let url = try #require(URL(string:
			"https://upos-sz-mirrorcoso1.bilivideo.com/upgcxcode/12/34/5678/5678-1-30080.m4s"
				+ "?e=abc&os=mcdn&trid=xyz&uparams=e,os,trid&deadline=1893456000"))
		#expect(CDNHostPolicy.canRewriteAsUPOS(url))
		#expect(CDNService.ali.safeRewriteURL(url)?.host() == CDNService.ali.host)
	}

	@Test("MCDN edge path is host-bound and must not rewrite")
	func mcdnEdgePath() throws {
		let url = try #require(URL(string:
			"https://xy123x456x789xy.mcdn.bilivideo.cn:4483/v1/resource/upgcxcode/12/34/5678/5678-1-30080.m4s"
				+ "?e=abc&os=mcdn&trid=xyz&uparams=e,os,trid"))
		#expect(!CDNHostPolicy.canRewriteAsUPOS(url))
		#expect(CDNService.ali.safeRewriteURL(url) == nil)
		#expect(CDNService.cos.safeRewriteURL(url) == nil)
		#expect(CDNService.hw.safeRewriteURL(url) == nil)
	}

	@Test("Missing uparams-declared signature parameter must not rewrite")
	func missingDeclaredParameter() throws {
		let url = try #require(URL(string:
			"https://upos-sz-mirrorcoso1.bilivideo.com/upgcxcode/12/34/5678/5678-1-30080.m4s"
				+ "?e=abc&os=mcdn&uparams=e,os,trid"))
		#expect(!CDNHostPolicy.canRewriteAsUPOS(url))
		#expect(CDNService.ali.safeRewriteURL(url) == nil)
	}

	@Test("Empty declared parameter value must not rewrite")
	func emptyDeclaredParameter() throws {
		let url = try #require(URL(string:
			"https://upos-sz-mirrorcoso1.bilivideo.com/upgcxcode/12/34/5678/5678-1-30080.m4s"
				+ "?e=abc&os=mcdn&trid=&uparams=e,os,trid"))
		#expect(!CDNHostPolicy.canRewriteAsUPOS(url))
	}

	@Test("No uparams declaration keeps the standard path rewriteable")
	func noUparams() throws {
		let url = try #require(URL(string:
			"https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/5678/5678-1-30080.m4s?e=abc"))
		#expect(CDNHostPolicy.canRewriteAsUPOS(url))
	}

	@Test("Non-upgcxcode paths must not rewrite")
	func otherPath() throws {
		let url = try #require(URL(string:
			"https://upos-sz-mirrorali.bilivideo.com/other/5678-1-30080.m4s?e=abc"))
		#expect(!CDNHostPolicy.canRewriteAsUPOS(url))
	}
}
