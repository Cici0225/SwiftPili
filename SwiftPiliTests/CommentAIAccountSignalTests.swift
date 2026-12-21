import Foundation
import Testing
@testable import SwiftPili

@Suite("AI account signals")
struct CommentAIAccountSignalTests {
	private func comment(_ text: String) throws -> CommentResult.CommentItem {
		let data = try JSONSerialization.data(withJSONObject: [
			"rpid": 1, "mid": 3632316305902216, "content": ["message": text], "ctime": 1700000000,
			"like": 0, "rcount": 0,
			"member": ["mid": "3632316305902216", "uname": "鱼不肥鱼要吃", "avatar": "https://example.com/a.jpg"]
		])
		return try JSONDecoder().decode(CommentResult.CommentItem.self, from: data)
	}

	@Test("LLM vocabulary and roleplay stage directions together reach the standard threshold")
	func textSignals() throws {
		let a = CommentAIHeuristicScorer.score(
			comment: try comment("回复 @虞下月华饭望舒 :我都犯过好多次了……这次就先不记下了，罚你两个token，下次注意一下。awa"),
			upMid: nil, currentUserMid: nil
		).score
		let b = CommentAIHeuristicScorer.score(
			comment: try comment("比把鱼抓进缸里更重要的是喂鱼吃饱饭。（拍肚皮）"),
			upMid: nil, currentUserMid: nil
		).score
		#expect(a >= 45)
		#expect(b >= 30)
		#expect(a + b / 2 >= CommentAIFilterSensitivity.standard.threshold)
	}

	@Test("Space info decodes ban and dispute notice, card falls back to spacesta")
	func spaceTags() throws {
		let info = try JSONDecoder().decode(UserInfo.self, from: Data("""
		{"mid":1,"name":"a","face":"f","silence":1,"sys_notice":{"content":"争议"}}
		""".utf8))
		#expect(info.isBanned)
		#expect(info.notice == "争议")
		let plain = try JSONDecoder().decode(UserInfo.self, from: Data(#"{"mid":1,"name":"a","face":"f","silence":0,"sys_notice":{}}"#.utf8))
		#expect(!plain.isBanned)
		#expect(plain.notice == nil)
		let card = try JSONDecoder().decode(UserCardResult.self, from: Data(#"{"card":{"mid":"1","name":"a","face":"f","spacesta":-2}}"#.utf8))
		#expect(UserInfo(card: card).isBanned)
	}
}
