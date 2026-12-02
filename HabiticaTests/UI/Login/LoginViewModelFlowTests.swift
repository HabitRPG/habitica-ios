//
//  LoginViewModelFlowTests.swift
//  HabiticaTests
//
//  LoginViewModel against stubbed auth endpoints: login, registration, username checks and Apple sign in.
//

import XCTest
import ReactiveSwift
import Habitica_Models
@testable import Habitica

/// Records what the view model asks the screen to do instead of presenting it.
final class SpyLoginViewController: LoginTableViewController {
    var errors: [String] = []
    var segues: [String] = []

    static func make() throws -> SpyLoginViewController {
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.finishEncoding()
        let coder = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
        coder.requiresSecureCoding = false
        return try XCTUnwrap(SpyLoginViewController(coder: coder))
    }

    override func showError(_ message: String) { errors.append(message) }
    override func showNextViewController(segueName: String) { segues.append(segueName) }
}

class LoginViewModelFlowTests: RepositoryTestCase {

    private var viewModel: LoginViewModel!
    private var screen: SpyLoginViewController!
    private let serverKeys = ["chosenServer", "customUrl", "customUrlEnabled"]
    private var savedServerDefaults: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in serverKeys {
            savedServerDefaults[key] = UserDefaults.standard.object(forKey: key)
        }
        viewModel = LoginViewModel()
        screen = try? SpyLoginViewController.make()
        viewModel.viewController = screen
    }

    override func tearDown() {
        // let in-flight callbacks land before the stubs go away
        drain(0.2)
        viewModel = nil
        screen = nil
        for key in serverKeys {
            UserDefaults.standard.set(savedServerDefaults[key], forKey: key)
        }
        savedServerDefaults = [:]
        UserManager.shared.logoutCompleted()
        super.tearDown()
    }

    // MARK: Helpers

    private func stubUserFetch() throws {
        stub("GET", "user", data: try userJSON())
        stub("GET", "tasks/user", data: "[]")
        stub("GET", "group-plans", data: "[]")
    }

    private func waitUntil(_ timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            drain(0.05)
        }
        XCTAssertTrue(condition(), "condition not met in time, requests: \(requestedPaths)", file: file, line: line)
    }

    private func body(of path: String) throws -> [String: Any] {
        let index = try XCTUnwrap(requestedPaths.firstIndex(of: path), "no \(path) in \(requestedPaths)")
        return try requestBody(index)
    }

    private func jwt(_ claims: [String: Any]) throws -> String {
        let payload = try JSONSerialization.data(withJSONObject: claims).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "header.\(payload).signature"
    }

    private func fillForm() {
        viewModel.username = "hero"
        viewModel.email = "hero@example.com"
        viewModel.password = "password1"
        viewModel.repeatPassword = "password1"
        viewModel.acceptedTerms = true
        viewModel.showUsernameView = true
    }

    // MARK: Login

    func testLoginSendsEmailAndPasswordAsCredentials() throws {
        stub("POST", "user/auth/local/login", status: 401, data: "null")
        viewModel.email = "hero@example.com"
        viewModel.password = "password1"

        viewModel.login()

        XCTAssertTrue(viewModel.showLoadingIndicator)
        waitForRequests(1)
        let body = try body(of: "POST user/auth/local/login")
        XCTAssertEqual(body["username"] as? String, "hero@example.com")
        XCTAssertEqual(body["password"] as? String, "password1")
    }

    func testSuccessfulLoginGoesToMainScreenAndClearsForm() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/login", data: #"{"id":"new-user","apiToken":"new-key","newUser":false}"#)
        fillForm()

        viewModel.login()

        waitUntil { screen.segues.contains("MainSegue") }
        XCTAssertEqual(AuthenticationManager.shared.currentUserId, "new-user")
        XCTAssertEqual(viewModel.username, "")
        XCTAssertEqual(viewModel.email, "")
        XCTAssertEqual(viewModel.password, "")
        XCTAssertEqual(viewModel.repeatPassword, "")
        XCTAssertFalse(viewModel.acceptedTerms)
        XCTAssertFalse(viewModel.showUsernameView)
        XCTAssertFalse(viewModel.showLoadingIndicator)
        XCTAssertEqual(screen.errors, [])
    }

    func testLoginOfNewUserGoesToSetup() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/login", data: #"{"id":"new-user","apiToken":"new-key","newUser":true}"#)
        viewModel.email = "hero@example.com"
        viewModel.password = "password1"

        viewModel.login()

        waitUntil { screen.segues.contains("SetupSegue") }
    }

    func testSuccessfulLoginNavigatesOnlyOnce() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/login", data: #"{"id":"new-user","apiToken":"new-key","newUser":true}"#)
        viewModel.email = "hero@example.com"
        viewModel.password = "password1"

        viewModel.login()
        waitUntil { screen.segues.contains("SetupSegue") }
        drain(0.5)

        XCTAssertEqual(screen.segues, ["SetupSegue"])
    }

    func testFailedLoginShowsErrorAndDoesNotNavigate() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/login", status: 401, data: "null")
        viewModel.email = "hero@example.com"
        viewModel.password = "wrong"

        viewModel.login()
        waitForRequests(1)
        drain(1)

        XCTAssertFalse(viewModel.showLoadingIndicator)
        XCTAssertEqual(screen.errors, [L10n.Login.authenticationError])
        XCTAssertEqual(screen.segues, [])
    }

    func testServerProductionLoginResetsCustomUrl() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/login", data: #"{"id":"new-user","apiToken":"new-key","newUser":false}"#)
        UserDefaults.standard.set("production", forKey: "chosenServer")
        UserDefaults.standard.set("https://example.com", forKey: "customUrl")
        UserDefaults.standard.set(true, forKey: "customUrlEnabled")

        viewModel.login()

        waitUntil { !screen.segues.isEmpty }
        XCTAssertNil(UserDefaults.standard.string(forKey: "customUrl"))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "customUrlEnabled"))
    }

    func testCustomServerLoginKeepsCustomUrl() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/login", data: #"{"id":"new-user","apiToken":"new-key","newUser":false}"#)
        UserDefaults.standard.set("custom", forKey: "chosenServer")
        UserDefaults.standard.set("https://example.com", forKey: "customUrl")
        UserDefaults.standard.set(true, forKey: "customUrlEnabled")

        viewModel.login()

        waitUntil { !screen.segues.isEmpty }
        XCTAssertEqual(UserDefaults.standard.string(forKey: "customUrl"), "https://example.com")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "customUrlEnabled"))
    }

    // MARK: Begin registration

    func testBeginRegistrationWithValidEmailShowsUsernameStepAndPrefills() throws {
        stub("POST", "user/auth/check-email", data: #"{"valid":true}"#)
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":true,"issues":[]}"#)
        viewModel.email = "new.hero@example.com"

        viewModel.beginRegistration()

        XCTAssertTrue(viewModel.showLoadingIndicator)
        waitUntil { viewModel.usernameValid == true }
        XCTAssertTrue(viewModel.showUsernameView)
        XCTAssertFalse(viewModel.showLoadingIndicator)
        XCTAssertEqual(viewModel.username, "new.hero")
        XCTAssertEqual(try body(of: "POST user/auth/check-email")["email"] as? String, "new.hero@example.com")
        XCTAssertEqual(screen.errors, [])
    }

    func testBeginRegistrationWithRejectedEmailShowsServerMessage() {
        stub("POST", "user/auth/check-email", data: #"{"valid":false,"error":"Email already taken"}"#)
        viewModel.email = "taken@example.com"

        viewModel.beginRegistration()

        waitUntil { !screen.errors.isEmpty }
        XCTAssertEqual(screen.errors, ["Email already taken"])
        XCTAssertFalse(viewModel.showUsernameView)
        XCTAssertFalse(viewModel.showLoadingIndicator)
    }

    func testBeginRegistrationWithRejectedEmailWithoutMessageShowsGenericMessage() {
        stub("POST", "user/auth/check-email", data: #"{"valid":false}"#)
        viewModel.email = "bad@example.com"

        viewModel.beginRegistration()

        waitUntil { !screen.errors.isEmpty }
        XCTAssertEqual(screen.errors, [L10n.Login.emailInvalid])
    }

    func testBeginRegistrationServerErrorStopsLoadingAndShowsError() {
        stub("POST", "user/auth/check-email", status: 500, data: "null")
        viewModel.email = "hero@example.com"

        viewModel.beginRegistration()
        waitForRequests(1)
        drain(0.5)

        XCTAssertFalse(viewModel.showUsernameView)
        XCTAssertFalse(viewModel.showLoadingIndicator)
        XCTAssertEqual(screen.errors, [L10n.Login.authenticationError])
    }

    // MARK: Username

    func testVerifyUsernameMarksUsableName() throws {
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":true,"issues":[]}"#)
        viewModel.username = "hero"

        viewModel.verifyUsername()

        waitUntil { viewModel.usernameValid != nil }
        XCTAssertEqual(viewModel.usernameValid, true)
        XCTAssertEqual(viewModel.usernameIssues, [])
        XCTAssertEqual(try body(of: "POST user/auth/verify-username")["username"] as? String, "hero")
    }

    func testVerifyUsernameKeepsTypedNameAndReportsIssues() {
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":false,"issues":["Username already taken."]}"#)
        viewModel.username = "taken"

        viewModel.verifyUsername()

        waitUntil { viewModel.usernameValid != nil }
        XCTAssertEqual(viewModel.usernameValid, false)
        XCTAssertEqual(viewModel.usernameIssues, ["Username already taken."])
        XCTAssertEqual(viewModel.username, "taken")
    }

    func testInitialVerifyClearsUnusablePrefilledName() {
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":false}"#)
        viewModel.username = "taken"

        viewModel.verifyUsername(initial: true)

        waitUntil { viewModel.usernameValid != nil }
        XCTAssertEqual(viewModel.usernameValid, false)
        XCTAssertEqual(viewModel.username, "")
        XCTAssertEqual(viewModel.usernameIssues, [])
    }

    func testVerifyEmptyUsernameMakesNoRequest() {
        viewModel.username = ""
        viewModel.verifyUsername()
        drain(0.2)
        XCTAssertEqual(requestedPaths, [])
    }

    func testPrefillUsernameStripsWhitespaceAndPlus() {
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":true}"#)
        viewModel.email = "hero+tag@example.com"

        viewModel.prefillUsername()

        XCTAssertEqual(viewModel.username, "herotag")
    }

    func testPrefillUsernameTruncatesToTwentyCharacters() {
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":true}"#)
        viewModel.email = "abcdefghijklmnopqrstuvwxyz@example.com"

        viewModel.prefillUsername()

        XCTAssertEqual(viewModel.username, "abcdefghijklmnopqrst")
        waitForRequests(1)
        XCTAssertEqual(try body(of: "POST user/auth/verify-username")["username"] as? String, "abcdefghijklmnopqrst")
    }

    func testPrefillUsernameIgnoresEmailWithSurroundingWhitespace() {
        viewModel.email = " hero@example.com "
        viewModel.prefillUsername()
        XCTAssertEqual(viewModel.username, "")
    }

    // MARK: Complete registration

    func testCompleteRegistrationRegistersLocalAccount() throws {
        try stubUserFetch()
        stub("POST", "user/auth/local/register", data: #"{"id":"new-user","apiToken":"new-key","newUser":true}"#)
        fillForm()

        viewModel.completeRegistration()

        XCTAssertTrue(viewModel.showLoadingIndicator)
        waitUntil { screen.segues.contains("SetupSegue") }
        let body = try body(of: "POST user/auth/local/register")
        XCTAssertEqual(body["username"] as? String, "hero")
        XCTAssertEqual(body["email"] as? String, "hero@example.com")
        XCTAssertEqual(body["password"] as? String, "password1")
        XCTAssertEqual(body["confirmPassword"] as? String, "password1")
        XCTAssertFalse(requestedPaths.contains("PUT user/auth/update-username"))
        XCTAssertEqual(AuthenticationManager.shared.currentUserId, "new-user")
    }

    func testCompleteRegistrationSendsTypedPasswordConfirmation() throws {
        stub("POST", "user/auth/local/register", status: 400, data: "null")
        fillForm()
        viewModel.repeatPassword = "different"

        viewModel.completeRegistration()
        waitForRequests(1)

        XCTAssertEqual(try body(of: "POST user/auth/local/register")["confirmPassword"] as? String, "different")
    }

    func testFailedRegistrationStopsLoadingAndShowsError() {
        stub("POST", "user/auth/local/register", status: 400, data: "null")
        fillForm()

        viewModel.completeRegistration()
        waitForRequests(1)
        drain(0.5)

        XCTAssertEqual(screen.segues, [])
        XCTAssertFalse(viewModel.showLoadingIndicator)
        XCTAssertEqual(screen.errors, [L10n.Login.authenticationError])
    }

    // MARK: Apple sign in

    func testAppleLoginTakesEmailFromToken() throws {
        stub("POST", "user/auth/apple", status: 401, data: "null")
        let token = try jwt(["email": "apple@example.com"])

        viewModel.performAppleLogin(identityToken: token, name: "Hero")

        XCTAssertEqual(viewModel.email, "apple@example.com")
        XCTAssertFalse(viewModel.needsEmailField)
        waitForRequests(1)
        let body = try body(of: "POST user/auth/apple")
        XCTAssertEqual(body["id_token"] as? String, token)
        XCTAssertEqual(body["allowRegister"] as? Bool, false)
    }

    func testAppleLoginWithoutEmailAsksForOne() throws {
        stub("POST", "user/auth/apple", status: 401, data: "null")

        viewModel.performAppleLogin(identityToken: try jwt(["sub": "1"]), name: "")

        XCTAssertTrue(viewModel.needsEmailField)
        // a social account without email may not submit the username step
        viewModel.acceptedTerms = true
        viewModel.usernameValid = true
        XCTAssertFalse(viewModel.canSubmitUsername)
        viewModel.email = "typed@example.com"
        XCTAssertTrue(viewModel.canSubmitUsername)
    }

    func testAppleLoginWithoutEmailKeepsTypedEmail() throws {
        stub("POST", "user/auth/apple", status: 401, data: "null")
        viewModel.email = "typed@example.com"

        viewModel.performAppleLogin(identityToken: try jwt([:]), name: "")

        XCTAssertFalse(viewModel.needsEmailField)
        XCTAssertEqual(viewModel.email, "typed@example.com")
    }

    func testAppleLoginOfExistingUserGoesToMainScreen() throws {
        try stubUserFetch()
        stub("POST", "user/auth/apple", data: #"{"id":"apple-user","apiToken":"apple-key","newUser":false}"#)

        viewModel.performAppleLogin(identityToken: try jwt(["email": "apple@example.com"]), name: "")

        waitUntil { screen.segues.contains("MainSegue") }
        XCTAssertFalse(viewModel.showUsernameView)
        XCTAssertEqual(AuthenticationManager.shared.currentUserId, "apple-user")
    }

    func testAppleLoginOfNewUserShowsUsernameStep() throws {
        stub("POST", "user/auth/apple", data: #"{"id":"apple-user","apiToken":"apple-key","newUser":true}"#)
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":true}"#)

        viewModel.performAppleLogin(identityToken: try jwt(["email": "apple.hero@example.com"]), name: "")

        waitUntil { viewModel.showUsernameView }
        XCTAssertEqual(viewModel.username, "apple.hero")
        XCTAssertEqual(screen.segues, [])
    }

    func testFailedAppleLoginShowsError() throws {
        stub("POST", "user/auth/apple", status: 401, data: "null")

        viewModel.performAppleLogin(identityToken: try jwt(["email": "apple@example.com"]), name: "")
        waitForRequests(1)
        drain(0.5)

        XCTAssertEqual(screen.segues, [])
        XCTAssertEqual(screen.errors, [L10n.Login.authenticationError])
    }

    func testCompleteRegistrationAfterAppleSignInRegistersAndSetsUsername() throws {
        try stubUserFetch()
        // updateUsername re-reads the stored user, so the login must be for the fixture user
        stub("POST", "user/auth/apple", data: #"{"id":"\#(userID)","apiToken":"apple-key","newUser":true}"#)
        stub("POST", "user/auth/verify-username", data: #"{"isUsable":true}"#)
        stub("PUT", "user/auth/update-username", data: "{}")
        stub("PUT", "user", data: try userJSON())
        let token = try jwt(["email": "apple.hero@example.com"])
        viewModel.performAppleLogin(identityToken: token, name: "")
        waitUntil { viewModel.showUsernameView }
        viewModel.username = "chosen"
        StubURLProtocol.requests = []

        viewModel.completeRegistration()

        waitUntil { screen.segues.contains("SetupSegue") }
        let login = try body(of: "POST user/auth/apple")
        XCTAssertEqual(login["allowRegister"] as? Bool, true)
        XCTAssertEqual(login["id_token"] as? String, token)
        XCTAssertEqual(try body(of: "PUT user/auth/update-username")["username"] as? String, "chosen")
        XCTAssertEqual(try body(of: "PUT user")["profile.name"] as? String, "chosen")
        XCTAssertFalse(requestedPaths.contains("POST user/auth/local/register"))
    }
}
