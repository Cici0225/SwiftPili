import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native Mine profile editor")
struct MineProfileTests {
    @Test func resizeRetainsBioDraftAndSelection() throws {
        let editor = Editor(user: try user(), notices: AppNoticeCenter(), isCurrent: { true }) { _ in }
        defer { editor.tearDown() }
        let bio = try control(UITextView.self, in: editor, section: 2, row: 0)
        bio.text = String(repeating: "尚未保存的简介", count: 15)
        let initial = bio.text
        let selection = NSRange(location: 3, length: 2)
        bio.selectedRange = selection
        for width: CGFloat in [358, 960, 320] {
            editor.view.frame = CGRect(x: 0, y: 0, width: width, height: 640)
            editor.view.layoutIfNeeded()
            #expect(bio.text == initial && bio.selectedRange == selection)
            let safeWidth = editor.view.safeAreaLayoutGuide.layoutFrame.width
            #expect(editor.tableView.contentInset.left == max(0, (safeWidth - ReadableWidth.form) / 2))
        }
    }

    private typealias Editor = MineProfileEditorController
    @MainActor private final class Session {
        var isCurrent = true
    }

    private func user(name: String = "Alice", sign: String = "Hello", mid: Int = 42) throws -> UserInfo {
        let data = try JSONSerialization.data(withJSONObject: ["mid": mid, "name": name, "sign": sign, "face": ""])
        return try JSONDecoder().decode(UserInfo.self, from: data)
    }

    private func control<T: UIView>(_ type: T.Type, in editor: Editor, section: Int, row: Int) throws -> T {
        editor.loadViewIfNeeded()
        let cell = editor.tableView(editor.tableView, cellForRowAt: .init(row: row, section: section))
        return try #require(cell.contentView.subviews.compactMap { $0 as? T }.first)
    }

    @Test("Rename needs a changed nonempty name and confirmation of the exact six-coin purchase")
    func rename() async throws {
        var saved: [Editor.Change] = []
        let editor = Editor(user: try user(), notices: AppNoticeCenter(), isCurrent: { true }) { saved.append($0) }
        let field = try control(UITextField.self, in: editor, section: 1, row: 0)
        let button = try control(UIButton.self, in: editor, section: 1, row: 1)
        #expect(editor.tableView.style == .insetGrouped)
        #expect(editor.numberOfSections(in: editor.tableView) == 3)
        #expect(field.text == "Alice")
        for value in ["\n  ", " Alice\n"] {
            field.text = value
            field.sendActions(for: .editingChanged)
            #expect(!button.isEnabled)
        }
        field.text = " Bob\n"
        field.sendActions(for: .editingChanged)
        #expect(button.isEnabled)
        let dialog = editor.renameDialog()
        #expect(dialog.title == String(localized: "Renaming costs 6 coins. Continue?"))
        #expect(dialog.actions.map(\.style) == [.default, .cancel])
        #expect(dialog.actions.first?.title == String(localized: "Rename (6 coins)"))
        #expect(editor.submitConfirmedName("Chris") == nil)
        #expect(saved.isEmpty)
        let task = try #require(editor.submitConfirmedName("Bob"))
        #expect(!button.isEnabled)
        #expect(editor.submitConfirmedName("Bob") == nil)
        await task.value
        editor.update(user: try user())
        #expect(!button.isEnabled)
        #expect(editor.submitConfirmedName("Bob") == nil)
        editor.update(user: try user(name: "Bob"))
        #expect(!button.isEnabled)
        #expect(saved == [.username("Bob")])
    }

    @Test("An account change before the save task starts invalidates a confirmed rename")
    func staleRename() async throws {
        let session = Session()
        let notices = AppNoticeCenter()
        let editor = Editor(user: try user(), notices: notices, isCurrent: { session.isCurrent }) { _ in
            Issue.record("A stale confirmation must not spend coins")
        }
        let field = try control(UITextField.self, in: editor, section: 1, row: 0)
        field.text = "Bob"
        field.sendActions(for: .editingChanged)
        let task = try #require(editor.submitConfirmedName("Bob"))
        session.isCurrent = false
        await task.value
        #expect(notices.message == nil && notices.alert == nil)
        #expect(editor.submitConfirmedName("Bob") == nil)
        editor.tearDown()
        #expect(editor.navigationItem.rightBarButtonItem?.isEnabled == false)
    }

    @Test("Bio preserves the draft across profile refreshes, trims on save and allows clearing")
    func bio() async throws {
        let notices = AppNoticeCenter()
        var saved: [Editor.Change] = []
        let editor = Editor(user: try user(), notices: notices, isCurrent: { true }) { saved.append($0) }
        let field = try control(UITextView.self, in: editor, section: 2, row: 0)
        let button = try control(UIButton.self, in: editor, section: 2, row: 1)
        #expect(!button.isEnabled)
        field.text = "  New\nbio  "
        editor.textViewDidChange(field)
        editor.update(user: try user(name: "Bob"))
        #expect(field.text == "  New\nbio  ")
        let task = try #require(editor.submitBio())
        #expect(button.configuration?.showsActivityIndicator == true)
        #expect(editor.submitBio() == nil)
        await task.value
        #expect(notices.message?.style == .success)
        #expect(button.configuration?.showsActivityIndicator == false)
        field.text = "\n"
        editor.textViewDidChange(field)
        await editor.submitBio()?.value
        #expect(saved == [.bio("New\nbio"), .bio("")])
    }

    @Test("Failed saves restore controls; stale sessions suppress results and further mutations")
    func session() async throws {
        let notices = AppNoticeCenter()
        let session = Session()
        var attempts = 0
        let editor = Editor(user: try user(), notices: notices, isCurrent: { session.isCurrent }) { _ in
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            session.isCurrent = false
        }
        let field = try control(UITextView.self, in: editor, section: 2, row: 0)
        let button = try control(UIButton.self, in: editor, section: 2, row: 1)
        field.text = "New"
        editor.textViewDidChange(field)
        await editor.submitBio()?.value
        #expect(notices.alert?.style == .error)
        #expect(button.isEnabled)
        notices.dismissAlert()
        await editor.submitBio()?.value
        #expect(!button.isEnabled)
        #expect(notices.message == nil && notices.alert == nil)
        #expect(editor.submitBio() == nil)
        #expect(attempts == 2)
    }

    @Test("Crop offsets clamp to coverage and scale about the same center as the square export")
    func geometry() {
        let viewport = CGSize(width: 368, height: 600)
        let wide = MineProfileCrop(image: CGSize(width: 800, height: 400), viewport: viewport,
                                   zoom: 0.1, offset: CGPoint(x: 900, y: -900))
        #expect(wide.diameter == 320 && wide.zoom == 1)
        #expect(wide.offset == CGPoint(x: 160, y: 0))
        #expect(wide.imageRect(in: CGRect(x: 24, y: 140, width: 320, height: 320)) ==
                CGRect(x: 24, y: 140, width: 640, height: 320))
        let output = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        #expect(wide.imageRect(in: output) == CGRect(x: 0, y: 0, width: 2048, height: 1024))
        let tall = MineProfileCrop(image: CGSize(width: 200, height: 400), viewport: CGSize(width: 500, height: 180),
                                   zoom: 9, offset: CGPoint(x: -1000, y: -1000))
        #expect(tall.diameter == 200 && tall.zoom == 5)
        #expect(tall.offset == CGPoint(x: -400, y: -900))
        #expect(tall.imageRect(in: output).maxX == 1024)
        #expect(tall.imageRect(in: output).maxY == 1024)
    }

    @Test("Orientation is normalized before cropping; cancel and teardown never upload")
    func cancellation() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 12)).image { _ in }
        let rotated = UIImage(cgImage: try #require(image.cgImage), scale: image.scale, orientation: .right)
        let upright = MineProfileCrop.upright(rotated)
        #expect(upright.imageOrientation == .up && upright.size == rotated.size)
        #expect(upright.scale == rotated.scale)
        var chosen = 0
        let crop = MineProfileCropController(image: rotated) { _ in chosen += 1 }
        crop.loadViewIfNeeded()
        crop.cancel()
        crop.choose()
        #expect(chosen == 0)
        let editor = Editor(user: try user(), notices: AppNoticeCenter(), isCurrent: { true }) { _ in
            Issue.record("Unexpected upload")
        }
        editor.loadViewIfNeeded()
        editor.tearDown()
        #expect(editor.upload(upright) == nil)
    }

    @Test("Confirmed crop produces a 1024-pixel JPEG and finishes even if the editor closes")
    func avatar() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let crop = MineProfileCrop(image: image.size, viewport: CGSize(width: 368, height: 600),
                                   zoom: 1, offset: CGPoint(x: 160, y: 0))
        let result = crop.render(image)
        #expect(result.scale == 1 && result.size == CGSize(width: 1024, height: 1024))
        let notices = AppNoticeCenter()
        var jpeg: Data?
        let editor = Editor(user: try user(), notices: notices, isCurrent: { true }) { change in
            if case .avatar(let data) = change { jpeg = data }
        }
        editor.loadViewIfNeeded()
        let upload = try #require(editor.upload(result))
        #expect(editor.upload(result) == nil)
        editor.tearDown()
        await upload.value
        let data = try #require(jpeg)
        #expect(data.starts(with: [0xff, 0xd8]))
        let decoded = try #require(UIImage(data: data))
        #expect(decoded.size == result.size)
        // The right side of the crop must still be red, not the transparent half of the source.
        let bitmap = try #require(decoded.cgImage)
        let pixel = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixel.draw(bitmap, in: CGRect(x: -900, y: -512, width: 1024, height: 1024))
        let rgba = try #require(pixel.data).assumingMemoryBound(to: UInt8.self)
        #expect(rgba[0] > 240 && rgba[1] < 15 && rgba[2] < 15)
        #expect(notices.message?.style == .success)
    }
}
