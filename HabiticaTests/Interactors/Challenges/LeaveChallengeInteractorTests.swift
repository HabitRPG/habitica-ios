//
//  LeaveChallengeInteractorTests.swift
//  HabiticaTests
//

import XCTest
import ReactiveSwift
import Habitica_Models
import Habitica_Database
@testable import Habitica

/// Answers the confirmation prompt from the test instead of presenting it.
private final class PromptlessLeaveChallengeInteractor: LeaveChallengeInteractor {
    var prompts: [(challenge: ChallengeProtocol, observer: Signal<(Bool, Bool, ChallengeProtocol), NSError>.Observer)] = []

    override func createConfirmationAlert(challenge: ChallengeProtocol, observer: Signal<(Bool, Bool, ChallengeProtocol), NSError>.Observer) {
        prompts.append((challenge, observer))
    }

    func answer(_ index: Int = 0, leave: Bool, keepTasks: Bool) {
        let prompt = prompts[index]
        prompt.observer.send(value: (leave, keepTasks, prompt.challenge))
    }
}

class LeaveChallengeInteractorTests: RepositoryTestCase {

    private var interactor: PromptlessLeaveChallengeInteractor!
    private var feedback: RecordingFeedback!
    private var outputs: [Bool] = []
    private var failures: [NSError] = []
    private var disposable: Disposable?
    private let local = SocialLocalRepository()
    private let viewController = UIViewController()

    override func setUp() {
        super.setUp()
        feedback = RecordingFeedback()
        let socialRepository = SocialRepository()
        socialRepository.feedback = feedback
        let taskRepository = TaskRepository()
        taskRepository.feedback = feedback
        interactor = PromptlessLeaveChallengeInteractor(presentingViewController: viewController,
                                                        socialRepository: socialRepository,
                                                        taskRepository: taskRepository)
        outputs = []
        failures = []
        disposable = interactor.reactive.observe { [weak self] event in
            switch event {
            case .value(let value): self?.outputs.append(value)
            case .failed(let error): self?.failures.append(error)
            default: break
            }
        }
    }

    override func tearDown() {
        disposable?.dispose()
        interactor = nil
        super.tearDown()
    }

    private func challenge(_ id: String?) -> ChallengeProtocol {
        let challenge = local.getNewChallenge()
        challenge.id = id
        challenge.name = "Challenge"
        return challenge
    }

    private func isChallengeMember(_ challengeID: String) -> Bool {
        let membership = firstValue(local.getChallengeMembership(userID: userID, challengeID: challengeID))
        return (membership ?? nil) != nil
    }

    private func waitForOutputs(_ count: Int = 1, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while outputs.count < count && Date() < deadline {
            drain(0.05)
        }
    }

    private func stubSuccess(_ challengeID: String = "c1", tasks: String = "[]") {
        stub("POST", "challenges/\(challengeID)/leave", data: #"{"id":"\#(challengeID)","name":"Challenge"}"#)
        stub("GET", "tasks/user", data: tasks)
    }

    // MARK: Prompt

    func testRunAsksForConfirmationBeforeAnyRequest() {
        interactor.run(with: challenge("c1"))
        XCTAssertEqual(interactor.prompts.count, 1)
        XCTAssertEqual(interactor.prompts.first?.challenge.id, "c1")
        drain()
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testClosingThePromptLeavesNothing() {
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: false, keepTasks: false)
        drain()
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertTrue(isChallengeMember("c1"))
        XCTAssertTrue(outputs.isEmpty)
        XCTAssertTrue(feedback.nothingShown)
    }

    // MARK: Leaving

    func testLeaveKeepingTasks() throws {
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        stubSuccess()
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForOutputs()
        XCTAssertEqual(outputs, [false])
        XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(requestedPaths, ["POST challenges/c1/leave", "GET tasks/user"])
        XCTAssertEqual(try requestBody()["keep"] as? String, "keep-all")
        XCTAssertFalse(isChallengeMember("c1"))
        XCTAssertEqual(feedback.toastTexts, [L10n.leftChallenge])
    }

    func testLeaveRemovingTasks() throws {
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        stubSuccess()
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: false)
        waitForOutputs()
        XCTAssertEqual(outputs, [false])
        XCTAssertEqual(try requestBody()["keep"] as? String, "remove-all")
        XCTAssertFalse(isChallengeMember("c1"))
    }

    func testTasksAreRefreshedAfterLeaving() {
        stubSuccess(tasks: #"[{"_id":"t1","type":"todo","text":"Kept task"}]"#)
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForOutputs()
        drain()
        let taskRepository = TaskRepository() // getTasks captures it weakly
        let tasks = firstValue(taskRepository.getTasks(type: .todo))?.value ?? []
        XCTAssertEqual(tasks.map(\.text), ["Kept task"])
    }

    func testOutputWaitsForTheTaskRefresh() {
        stub("POST", "challenges/c1/leave", data: #"{"id":"c1"}"#)
        stub("GET", "tasks/user", data: "[]", delay: 1)
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForRequests(2)
        XCTAssertTrue(outputs.isEmpty, "the result is only sent once the tasks are reloaded")
        waitForOutputs()
        XCTAssertEqual(outputs, [false])
    }

    func testRefusedLeaveIsRolledBackAndSendsNothing() {
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        stub("POST", "challenges/c1/leave", status: 401, data: "null")
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForRequests(1)
        drain(0.5)
        XCTAssertEqual(requestedPaths, ["POST challenges/c1/leave"], "tasks are not reloaded after a failure")
        XCTAssertTrue(isChallengeMember("c1"))
        // the repository swallows the error: subscribers get neither a value nor a failure
        XCTAssertTrue(outputs.isEmpty)
        XCTAssertTrue(failures.isEmpty)
        XCTAssertTrue(feedback.toasts.isEmpty)
    }

    func testFailedTaskRefreshStillLeavesButSendsNothing() {
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        stub("POST", "challenges/c1/leave", data: #"{"id":"c1"}"#)
        stub("GET", "tasks/user", status: 500, data: "null")
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForRequests(2)
        drain(0.5)
        XCTAssertFalse(isChallengeMember("c1"))
        XCTAssertTrue(outputs.isEmpty)
        XCTAssertTrue(failures.isEmpty)
    }

    // MARK: Edge cases

    func testLeavingAChallengeTheUserIsNotInStillAsksTheServer() {
        stubSuccess("other")
        interactor.run(with: challenge("other"))
        interactor.answer(leave: true, keepTasks: true)
        waitForOutputs()
        XCTAssertEqual(outputs, [false])
        XCTAssertEqual(requestedPaths.first, "POST challenges/other/leave")
        XCTAssertFalse(isChallengeMember("other"))
    }

    func testChallengeWithoutIDPostsAnEmptyID() {
        // current behaviour: no guard, the request goes to "challenges//leave" and the server rejects it
        interactor.run(with: challenge(nil))
        interactor.answer(leave: true, keepTasks: true)
        waitForRequests(1)
        drain()
        let path = StubURLProtocol.requests.first?.url?.path ?? ""
        XCTAssertTrue(path.hasSuffix("challenges//leave") || path.hasSuffix("challenges/leave"), path)
        XCTAssertTrue(outputs.isEmpty)
    }

    func testPromptAnsweredTwiceLeavesOnce() {
        // one prompt, one answer: a second tap on the same prompt is ignored
        stubSuccess()
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForOutputs()
        interactor.answer(leave: true, keepTasks: true)
        drain()
        XCTAssertEqual(requestedPaths.filter { $0 == "POST challenges/c1/leave" }.count, 1)
        XCTAssertEqual(outputs, [false])
    }

    func testSecondRunAfterClosingLeaves() {
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: false, keepTasks: false)
        stubSuccess("c2")
        interactor.run(with: challenge("c2"))
        XCTAssertEqual(interactor.prompts.count, 2, "the second prompt is shown")
        interactor.answer(1, leave: true, keepTasks: true)
        drain(0.5)
        XCTAssertEqual(requestedPaths, ["POST challenges/c2/leave", "GET tasks/user"])
    }

    func testSecondRunAfterLeavingLeavesTheOtherChallenge() {
        stubSuccess("c1")
        stubSuccess("c2")
        interactor.run(with: challenge("c1"))
        interactor.answer(leave: true, keepTasks: true)
        waitForOutputs()
        interactor.run(with: challenge("c2"))
        XCTAssertEqual(interactor.prompts.count, 2, "the second prompt is shown")
        interactor.answer(1, leave: true, keepTasks: false)
        waitForOutputs(2, timeout: 1)
        XCTAssertEqual(outputs, [false, false])
        XCTAssertEqual(requestedPaths, ["POST challenges/c1/leave", "GET tasks/user", "POST challenges/c2/leave", "GET tasks/user"])
    }

    // MARK: Alert

    func testAlertOffersKeepDeleteAndClose() {
        let (_, observer) = Signal<(Bool, Bool, ChallengeProtocol), NSError>.pipe()
        let alert = interactor.makeConfirmationAlert(challenge: challenge("c1"), observer: observer)
        alert.loadViewIfNeeded()
        alert.viewWillAppear(false) // buttons are added here
        let titles = buttons(in: alert.view).map { button in
            button.configuration?.attributedTitle.map { String($0.characters) } ?? button.title(for: .normal)
        }
        XCTAssertEqual(titles, [L10n.leaveAndKeepTasks, L10n.leaveAndDeleteTasks, L10n.close])
    }

    func testAlertButtonsAnswerThePrompt() {
        let expected: [(leave: Bool, keep: Bool)] = [(true, true), (true, false), (false, false)]
        for (index, answer) in expected.enumerated() {
            let (signal, observer) = Signal<(Bool, Bool, ChallengeProtocol), NSError>.pipe()
            let alert = interactor.makeConfirmationAlert(challenge: challenge("c1"), observer: observer)
            alert.loadViewIfNeeded()
            alert.viewWillAppear(false) // buttons are added here
            let sent = expectation(description: "answer \(index)")
            var received: (Bool, Bool, ChallengeProtocol)?
            signal.observeResult { result in
                received = try? result.get()
                sent.fulfill()
            }
            let found = buttons(in: alert.view)
            guard found.count == expected.count else {
                return XCTFail("expected \(expected.count) buttons, found \(found.count)")
            }
            found[index].sendActions(for: .touchUpInside)
            wait(for: [sent], timeout: 2)
            XCTAssertEqual(received?.0, answer.leave, "button \(index)")
            XCTAssertEqual(received?.1, answer.keep, "button \(index)")
            XCTAssertEqual(received?.2.id, "c1")
        }
    }

    private func buttons(in view: UIView) -> [UIButton] {
        return view.subviews.flatMap { subview -> [UIButton] in
            if let button = subview as? UIButton { return [button] }
            return buttons(in: subview)
        }
    }
}
