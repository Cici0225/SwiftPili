import Observation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite(.serialized)
struct LoginPageTests {
    @Test func userIDCacheRetriesTransientErrorsAndRemembersConfirmedMisses() {
        var cache = AuthManager.UserIDCache.unread
        var reads = 0
        let transient = cache.resolve { reads += 1; return .unavailable }
        #expect(transient == nil)
        let absent = cache.resolve { reads += 1; return .notFound }
        #expect(absent == nil)
        for _ in 0..<100 {
            let missing = cache.resolve { reads += 1; return .unavailable }
            #expect(missing == nil)
        }
        #expect(reads == 2)
        cache = .resolved("42")
        let loggedIn = cache.resolve { reads += 1; return .notFound }
        #expect(loggedIn == "42")
        cache = .resolved(nil)
        let loggedOut = cache.resolve { reads += 1; return .value("42") }
        #expect(loggedOut == nil)
        #expect(reads == 2)

        cache = .unread
        let restored = cache.resolve { reads += 1; return .value("100") }
        let repeated = cache.resolve { reads += 1; return .unavailable }
        #expect(restored == "100" && restored == repeated && reads == 3)
    }

    @Test func loginAndAccountColumnsTrackTheAvailableWidth() throws {
        let account = AccountSwitcherController(store: LoginTestAccounts())
        defer { account.tearDown() }
        let form = UIViewController()
        let stack = LoginForm.installStack(in: form.view)
        let scroll = try #require(stack.superview as? UIScrollView)
        for (owner, column) in [(form, scroll), (account as UIViewController, account.tableView as UIScrollView)] {
            for width: CGFloat in [358, 960, 320] {
                owner.view.frame = CGRect(x: 0, y: 0, width: width, height: 640)
                owner.view.layoutIfNeeded()
                let safe = owner.view.safeAreaLayoutGuide.layoutFrame
                #expect(column.frame.width == min(safe.width, ReadableWidth.form))
                #expect(column.frame.midX == safe.midX)
            }
        }
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        try #require(condition())
    }

    @Test func switchingMethodsRetiresQRAndDiscardsPassword() async throws {
        let qr = TestQRModel()
        let page = LoginPageController { method in
            switch method {
            case .qr: QRLoginController(model: qr)
            case .password: PasswordLoginView()
            case .sms: LoginPanelController()
            }
        }
        var completions = 0
        page.onLogin = { completions += 1 }
        page.loadViewIfNeeded()
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        try await waitFor { qr.generations == 1 }
        #expect(page.methods.numberOfSegments == 3)
        let stale = page.panel?.onLogin
        page.methods.selectedSegmentIndex = LoginMethod.password.rawValue
        page.methods.sendActions(for: .valueChanged)
        #expect(qr.cancellations == 1)
        stale?()
        #expect(completions == 0)
        let form = try #require(page.panel as? PasswordLoginView)
        #expect(form.username.textContentType == .username)
        #expect(form.password.textContentType == .password)
        #expect(form.password.isSecureTextEntry)
        form.username.text = "sample"
        form.username.sendActions(for: .editingChanged)
        #expect(!form.submit.isEnabled)
        form.password.text = "placeholder"
        form.password.sendActions(for: .editingChanged)
        #expect(form.submit.isEnabled)
        page.methods.selectedSegmentIndex = LoginMethod.qr.rawValue
        page.methods.sendActions(for: .valueChanged)
        #expect(form.model.password.isEmpty)
        try await waitFor { qr.generations == 2 }
        page.beginAppearanceTransition(false, animated: false)
        page.endAppearanceTransition()
        #expect(qr.state == .idle)
        #expect(qr.cancellations == 2)
        page.tearDown()
        #expect(page.children.isEmpty)
    }

    @Test func loginSuccessDismissesOnceEvenWhenTheButtonIsDisabled() async throws {
        let form = PasswordLoginView()
        let page = LoginPageController { _ in form }
        var completions = 0
        page.onLogin = { completions += 1 }
        page.loadViewIfNeeded()
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        defer { page.tearDown() }
        #expect(!form.submit.isEnabled)
        form.model.isLoading = true
        try await waitFor { form.submit.configuration?.showsActivityIndicator == true }
        form.model.loginSuccess = true
        try await waitFor { completions == 1 }
        form.model.isLoading = false
        try await waitFor { form.submit.configuration?.showsActivityIndicator == false }
        #expect(completions == 1)
    }

    @Test func smsActionsFollowCooldownAndCodeStateWithoutRequestingSMS() async throws {
        let form = SMSLoginView()
        form.loadViewIfNeeded()
        defer { form.tearDown() }
        #expect(form.code.isHidden)
        #expect(form.phone.keyboardType == .phonePad)
        #expect(form.code.keyboardType == .numberPad)
        #expect(form.code.textContentType == .oneTimeCode)
        #expect(!form.submit.isEnabled)
        form.phone.text = "000"
        form.phone.sendActions(for: .editingChanged)
        #expect(form.submit.isEnabled)
        form.model.cooldown = 10
        try await waitFor { !form.submit.isEnabled }
        form.model.codeSent = true
        try await waitFor { !form.code.isHidden }
        #expect(!form.submit.isEnabled)
        form.code.text = "000000"
        form.code.sendActions(for: .editingChanged)
        #expect(form.submit.isEnabled)
        form.model.isLoading = true
        try await waitFor { !form.submit.isEnabled }
        form.model.isLoading = false
        form.model.errorMessage = "sample error"
        try await waitFor { form.error.text == "sample error" && form.submit.isEnabled }
    }

    @Test func regionSearchMatchesNameAndDialCode() throws {
        let picker = LoginRegionPicker(style: .insetGrouped)
        picker.countries = [.init(id: 1, cname: "North", countryId: "12"), .init(id: 2, cname: "South", countryId: "34")]
        picker.loadViewIfNeeded()
        let search = try #require(picker.navigationItem.searchController)
        var selected: String?
        picker.onSelect = { selected = $0.countryId }
        for (query, expected) in [("sOu", "34"), ("12", "12")] {
            search.searchBar.text = query
            picker.updateSearchResults(for: search)
            #expect(picker.tableView.numberOfRows(inSection: 0) == 1)
            picker.tableView(picker.tableView, didSelectRowAt: .init(row: 0, section: 0))
            #expect(selected == expected)
        }
    }

    @Test func geetestBindsNativeTokenOnceAndRejectsIncompleteResponses() throws {
        var results: [CaptchaValidation?] = []
        let handler = GeetestView.Handler(token: "local") { results.append($0) }
        handler.receive("not-json")
        handler.receive(#"{"type":"success","challenge":"one","validate":"two","token":"ignored"}"#)
        handler.receive(#"{"type":"close"}"#)
        #expect(results.count == 1)
        let validation = try #require(results.first ?? nil)
        #expect(validation.token == "local")
        #expect(validation.challenge == "one")
        #expect(validation.validate == "two")
        #expect(validation.seccode == "two|jordan")
        for message in [#"{"type":"close"}"#, #"{"type":"error"}"#, #"{"type":"success","challenge":"one"}"#] {
            var failed = false
            let other = GeetestView.Handler(token: "local") { failed = $0 == nil }
            other.receive(message)
            #expect(failed)
        }
        let html = GeetestView.geetestHTML(gt: "</script><test>", challenge: "sample")
        #expect(!html.contains("<test>"))
    }

    @Test func cookieImportRequiresAllThreeValuesAndPreservesPadding() throws {
        #expect(QRLoginCredentials(cookieString: "SESSDATA=a; bili_jct=b") == nil)
        #expect(QRLoginCredentials(cookieString: "DedeUserID=1; SESSDATA=a") == nil)
        #expect(QRLoginCredentials(cookieString: "DedeUserID=1; bili_jct=b") == nil)
        #expect(QRLoginCredentials(cookieString: "SESSDATA=; DedeUserID=1; bili_jct=b") == nil)
        let cookies = try #require(QRLoginCredentials(cookieString: "ignored; SESSDATA=test==; bili_jct=b; DedeUserID=1; DedeUserID__ckMd5=c"))
        #expect(cookies.sessData == "test==")
        #expect(cookies.biliJct == "b")
        #expect(cookies.dedeUserID == "1")
        #expect(cookies.ckMd5 == "c")
    }

    @Test func cancelledDepartureDeliversPendingSuccessOnce() throws {
        for pushed in [true, false] {
            let page = LoginPageController(pushed: pushed) { _ in LoginPanelController() }
            defer { page.tearDown() }
            var completions = 0
            page.onLogin = { completions += 1 }
            page.loadViewIfNeeded()
            page.beginAppearanceTransition(true, animated: false)
            page.endAppearanceTransition()
            let success = try #require(page.panel?.onLogin)
            page.beginAppearanceTransition(false, animated: true)
            success()
            #expect(completions == 0)
            // Reverse the disappearance before it completes, like a cancelled swipe.
            page.beginAppearanceTransition(true, animated: true)
            page.endAppearanceTransition()
            success()
            #expect(completions == 1)
            #expect(!page.methods.isEnabled)
        }
    }

    @Test func completedDepartureDiscardsPendingSuccess() throws {
        let page = LoginPageController(pushed: true) { _ in LoginPanelController() }
        var completions = 0
        page.onLogin = { completions += 1 }
        page.loadViewIfNeeded()
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        let success = try #require(page.panel?.onLogin)
        page.beginAppearanceTransition(false, animated: true)
        success()
        page.endAppearanceTransition()
        success()
        #expect(page.panel?.active == false)
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        #expect(completions == 0)
        page.tearDown()
        success()
        #expect(completions == 0)
    }

    @Test func accountActionsUseDisplayedIdentityAndIgnoreRemovedRows() async throws {
        let store = LoginTestAccounts()
        let page = AccountSwitcherController(store: store) {
            LoginPageController(pushed: true) { _ in LoginPanelController() }
        }
        let navigation = UINavigationController(rootViewController: page)
        navigation.loadViewIfNeeded()
        var switches = 0
        page.onSwitch = { switches += 1 }
        page.loadViewIfNeeded()
        let first = IndexPath(row: 0, section: 0), second = IndexPath(row: 1, section: 0)
        let add = IndexPath(row: 0, section: 1)
        #expect(page.rows.first?.title == "UID 1")
        #expect(page.rows.first?.active == true)
        #expect(page.rows.last?.subtitle == String(localized: "Session expired — log in again"))
        #expect(!page.tableView(page.tableView, canEditRowAt: add))
        page.tableView(page.tableView, didSelectRowAt: add)
        let login = try #require(navigation.topViewController as? LoginPageController)
        let stale = try #require(login.onLogin)
        page.tableView(page.tableView, didSelectRowAt: add)
        #expect(navigation.viewControllers.count == 2)
        #expect(!page.remove("1"))
        navigation.popViewController(animated: false)
        #expect(navigation.topViewController === page)
        page.tableView(page.tableView, didSelectRowAt: first)
        #expect(switches == 0)
        store.accounts.reverse()
        page.tableView(page.tableView, didSelectRowAt: second)
        #expect(store.activeMid == "2")
        #expect(switches == 1)
        try await waitFor { page.rows.first?.mid == "2" && page.rows.first?.active == true }
        let delete = try #require(page.tableView(page.tableView, trailingSwipeActionsConfigurationForRowAt: first)?.actions.first)
        store.accounts.reverse()
        delete.handler(delete, UIView()) { _ in }
        #expect(store.removed == ["2"])
        #expect(!page.remove("2"))
        page.tableView(page.tableView, didSelectRowAt: first)
        #expect(switches == 1)
        #expect(page.remove("1"))
        try await waitFor { page.rows.isEmpty }
        #expect(page.tableView.numberOfSections == 1)
        page.tableView(page.tableView, didSelectRowAt: first)
        let next = try #require(navigation.topViewController as? LoginPageController)
        #expect(next !== login)
        stale()
        #expect(navigation.topViewController === next)
        next.onLogin?()
        #expect(navigation.topViewController === page)
        #expect(switches == 1)
        page.tearDown()
    }
}

@MainActor @Observable
private final class TestQRModel: LoginQRModel {
    var state = QRCodeLoginViewModel.State.idle
    var generations = 0
    var cancellations = 0

    func generateQRCode() async {
        generations += 1
        state = .scanning
    }

    func cancel() {
        cancellations += 1
        state = .idle
    }
}

@MainActor @Observable
private final class LoginTestAccounts: AccountSwitcherStore {
    var accounts: [StoredAccount] = [
        .init(mid: "1", name: "", sessData: "", biliJct: ""),
        .init(mid: "2", name: "Sample", sessData: "", biliJct: "", sessionExpired: true),
    ]
    var activeMid: String? = "1"
    var removed: [String] = []

    func switchTo(_ mid: String) { activeMid = mid }

    func remove(_ mid: String) {
        removed.append(mid)
        accounts.removeAll { $0.mid == mid }
        if activeMid == mid { activeMid = nil }
    }
}
