//
//  ChallengeFormViewModelTests.swift
//  HabiticaTests
//
//  The view model runs against the real repositories; the server is StubURLProtocol.
//

import XCTest
import ReactiveSwift
import Habitica_Models
import Habitica_API_Client
import Habitica_Database
@testable import Habitica

class ChallengeFormViewModelTests: RepositoryTestCase {

    private var viewModel: ChallengeFormViewModel!
    private var dismissCount = 0
    private let socialLocal = SocialLocalRepository()
    private let taskTypes: [TaskType] = [.habit, .daily, .todo, .reward]

    override func setUp() {
        super.setUp()
        dismissCount = 0
    }

    override func tearDown() {
        viewModel?.dispose()
        viewModel = nil
        drain(0.1)
        super.tearDown()
    }

    // MARK: Helpers

    /// A view model whose user (83 gems, party MOCKPARTY) has loaded.
    @discardableResult
    private func makeViewModel(file: StaticString = #filePath, line: UInt = #line) throws -> ChallengeFormViewModel {
        try storeFixtureUser()
        let model = ChallengeFormViewModel()
        model.onDismiss = { [weak self] in self?.dismissCount += 1 }
        viewModel = model
        XCTAssertTrue(waitUntil { model.userGemCount == 83 }, "user never loaded", file: file, line: line)
        return model
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            drain(0.05)
        }
        return condition()
    }

    private func task(_ id: String?, type: String, text: String = "Task") throws -> TaskProtocol {
        let idPart = id.map { #""_id":"\#($0)","# } ?? ""
        return try JSONDecoder().decode(APITask.self, from: Data(#"{\#(idPart)"type":"\#(type)","text":"\#(text)"}"#.utf8))
    }

    private func challenge(_ json: String) throws -> ChallengeProtocol {
        return try JSONDecoder().decode(APIChallenge.self, from: Data(json.utf8))
    }

    private func fillValidForm(_ model: ChallengeFormViewModel) throws {
        model.name = "Read more"
        model.summary = "Read every day"
        model.description = "A long description"
        model.challengeTag = "read"
        model.challengeCategories = [.academics, .selfImprovement]
        model.prizeAmount = 5
        model.habits = [try task(nil, type: "habit", text: "H")]
    }

    private func body(of path: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let index = try XCTUnwrap(requestedPaths.firstIndex(of: path), "no \(path) in \(requestedPaths)", file: file, line: line)
        return try requestBody(index)
    }

    private func count(_ path: String) -> Int {
        return requestedPaths.filter { $0 == path }.count
    }

    /// Stores challenge c1 (in the party) with a habit t1 and a todo t2.
    private func storeEditableChallenge() throws -> ChallengeProtocol {
        let stored = try challenge(#"""
            {"id":"c1","name":"Old","summary":"Old summary","description":"Old notes","shortName":"old","prize":7,
             "group":{"_id":"party-1","name":"My Party"},
             "categories":[{"slug":"finance","name":"Finance"},{"slug":"not_a_category","name":"?"}]}
            """#)
        socialLocal.save(stored)
        socialLocal.save(challengeID: "c1", tasks: [try task("t1", type: "habit"), try task("t2", type: "todo")], order: [:])
        drain(0.1)
        return stored
    }

    // MARK: Initial state

    func testInitialStateIsCreatingAPublicChallenge() throws {
        let model = try makeViewModel()
        XCTAssertFalse(model.isEditing)
        XCTAssertEqual(model.steps, [.prize, .info, .tags, .tasks])
        XCTAssertEqual(model.currentStepIndex, 0)
        XCTAssertEqual(model.prizeAmount, 1)
        XCTAssertEqual(model.challengeLocation?.id, Constants.TAVERN_ID)
        XCTAssertTrue(model.isPublicChallenge)
        XCTAssertEqual(model.minGemAmount, 1)
        XCTAssertFalse(model.canSave)
        XCTAssertFalse(model.isSaving)
    }

    func testPartyIsOfferedAsSecondLocation() throws {
        stub("GET", "groups/MOCKPARTY", data: try fixture("party"))
        let model = try makeViewModel()
        XCTAssertTrue(waitUntil { model.challengeLocations.count == 2 })
        XCTAssertEqual(model.challengeLocations.map(\.id), [Constants.TAVERN_ID, "MOCKPARTY"])
        XCTAssertEqual(model.challengeLocations[1].name, "Noobs")
        XCTAssertEqual(model.challengeLocation?.id, Constants.TAVERN_ID, "the default stays public")
    }

    func testGroupPlansAreAppendedOnce() throws {
        let plans = try JSONDecoder().decode([APIGroupPlan].self, from: Data(#"[{"id":"plan-1","name":"Team"},{"id":"plan-2","name":"Family"}]"#.utf8))
        UserLocalRepository().save(userID: userID, plans: plans)
        let model = try makeViewModel()
        XCTAssertTrue(waitUntil { model.challengeLocations.contains { $0.id == "plan-2" } })
        // a second emission of the same plans must not duplicate them
        UserLocalRepository().save(userID: userID, plans: plans)
        drain()
        XCTAssertEqual(model.challengeLocations.filter { $0.id == "plan-1" }.count, 1)
        XCTAssertEqual(model.challengeLocations.filter { $0.id == "plan-2" }.count, 1)
        XCTAssertEqual(model.challengeLocations.first?.id, Constants.TAVERN_ID)
    }

    // MARK: Prize validation

    func testPublicPrizeMustBeBetweenOneAndBalance() throws {
        let model = try makeViewModel()
        let expected: [Int: Bool] = [-1: false, 0: false, 1: true, 50: true, 83: true, 84: false, Int.max: false]
        for (amount, complete) in expected {
            model.prizeAmount = amount
            XCTAssertEqual(model.isComplete(step: .prize), complete, "prize \(amount)")
        }
    }

    func testPrivatePrizeMayBeZero() throws {
        let model = try makeViewModel()
        model.challengeLocation = ChallengeLocation(id: "party-1", name: "Party")
        XCTAssertFalse(model.isPublicChallenge)
        XCTAssertEqual(model.minGemAmount, 0)
        let expected: [Int: Bool] = [-1: false, 0: true, 83: true, 84: false]
        for (amount, complete) in expected {
            model.prizeAmount = amount
            XCTAssertEqual(model.isComplete(step: .prize), complete, "prize \(amount)")
        }
    }

    func testNoLocationCountsAsPrivate() throws {
        let model = try makeViewModel()
        model.challengeLocation = nil
        XCTAssertFalse(model.isPublicChallenge)
        model.prizeAmount = 0
        XCTAssertTrue(model.isComplete(step: .prize))
    }

    func testPrizeIsIncompleteWithoutGems() {
        // no user stored: balance stays 0
        let model = ChallengeFormViewModel()
        viewModel = model
        drain(0.1)
        XCTAssertEqual(model.userGemCount, 0)
        model.prizeAmount = 1
        XCTAssertFalse(model.isComplete(step: .prize))
        model.challengeLocation = ChallengeLocation(id: "party-1", name: "Party")
        model.prizeAmount = 0
        XCTAssertTrue(model.isComplete(step: .prize))
    }

    // MARK: Info, tags and tasks validation

    func testInfoNeedsNameSummaryAndDescription() throws {
        let model = try makeViewModel()
        XCTAssertFalse(model.isComplete(step: .info))
        model.name = "N"
        model.summary = "S"
        XCTAssertFalse(model.isComplete(step: .info))
        model.description = "D"
        XCTAssertTrue(model.isComplete(step: .info))
        for keyPath in [\ChallengeFormViewModel.name, \.summary, \.description] {
            let old = model[keyPath: keyPath]
            model[keyPath: keyPath] = ""
            XCTAssertFalse(model.isComplete(step: .info), "\(keyPath) empty")
            model[keyPath: keyPath] = old
        }
        // creating does not need tags on the info step
        XCTAssertTrue(model.challengeTag.isEmpty)
        XCTAssertTrue(model.isComplete(step: .info))
    }

    func testWhitespaceOnlyInfoIsAccepted() throws {
        // documents current behaviour: input is not trimmed, so blanks pass the local check
        let model = try makeViewModel()
        model.name = "   "
        model.summary = "\n"
        model.description = " "
        XCTAssertTrue(model.isComplete(step: .info))
    }

    func testTagsNeedTagAndOneToThreeCategories() throws {
        let model = try makeViewModel()
        model.challengeCategories = [.finance]
        XCTAssertFalse(model.isComplete(step: .tags), "tag missing")
        model.challengeTag = "tag"
        model.challengeCategories = []
        XCTAssertFalse(model.isComplete(step: .tags), "no category")
        model.challengeCategories = [.finance]
        XCTAssertTrue(model.isComplete(step: .tags))
        model.challengeCategories = [.finance, .creativity, .academics]
        XCTAssertTrue(model.isComplete(step: .tags))
        model.challengeCategories = [.finance, .creativity, .academics, .spirituality]
        XCTAssertFalse(model.isComplete(step: .tags), "four categories")
    }

    func testTasksNeedAtLeastOneTaskOfAnyType() throws {
        let model = try makeViewModel()
        XCTAssertFalse(model.isComplete(step: .tasks))
        for type in taskTypes {
            model.updateTaskListFor(taskType: type, updatedList: [try task(nil, type: type.rawValue)])
            XCTAssertTrue(model.isComplete(step: .tasks), "\(type)")
            model.updateTaskListFor(taskType: type, updatedList: [])
        }
        XCTAssertFalse(model.isComplete(step: .tasks))
    }

    func testCanSaveNeedsEveryStep() throws {
        let model = try makeViewModel()
        try fillValidForm(model)
        XCTAssertTrue(model.canSave)
        model.prizeAmount = 84
        XCTAssertFalse(model.canSave, "prize over balance")
        model.prizeAmount = 5
        model.challengeTag = ""
        XCTAssertFalse(model.canSave, "tags")
        model.challengeTag = "read"
        model.habits = []
        XCTAssertFalse(model.canSave, "tasks")
    }

    // MARK: Categories

    func testCategoryTappedTogglesAndCapsAtThree() throws {
        let model = try makeViewModel()
        model.categoryTapped(category: .finance)
        XCTAssertEqual(model.challengeCategories, [.finance])
        model.categoryTapped(category: .finance)
        XCTAssertTrue(model.challengeCategories.isEmpty)

        model.categoryTapped(category: .finance)
        model.categoryTapped(category: .creativity)
        model.categoryTapped(category: .academics)
        model.categoryTapped(category: .spirituality)
        XCTAssertEqual(model.challengeCategories, [.finance, .creativity, .academics], "a fourth is ignored")

        model.categoryTapped(category: .creativity)
        model.categoryTapped(category: .spirituality)
        XCTAssertEqual(model.challengeCategories, [.finance, .academics, .spirituality], "room again after removing one")
    }

    // MARK: Step navigation

    func testStepNavigationStopsAtBothEnds() throws {
        let model = try makeViewModel()
        XCTAssertFalse(model.hasPreviousStep)
        XCTAssertTrue(model.hasNextStep)
        model.showPreviousStep()
        XCTAssertEqual(model.currentStepIndex, 0)
        for expected in 1...3 {
            model.showNextStep()
            XCTAssertEqual(model.currentStepIndex, expected)
        }
        XCTAssertFalse(model.hasNextStep)
        XCTAssertTrue(model.hasPreviousStep)
        model.showNextStep()
        XCTAssertEqual(model.currentStepIndex, 3)
        model.showPreviousStep()
        XCTAssertEqual(model.currentStepIndex, 2)
    }

    func testNavigationWithoutCurrentStepDoesNothing() throws {
        let model = try makeViewModel()
        model.currentStepIndex = nil
        XCTAssertFalse(model.hasPreviousStep)
        XCTAssertTrue(model.hasNextStep)
        model.showNextStep()
        model.showPreviousStep()
        XCTAssertNil(model.currentStepIndex)
    }

    func testEditingHasTwoSteps() throws {
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertEqual(model.steps, [.info, .tasks])
        model.showNextStep()
        model.showNextStep()
        XCTAssertEqual(model.currentStepIndex, 1)
        XCTAssertFalse(model.hasNextStep)
    }

    // MARK: Task lists

    func testTaskListsRoundTripPerType() throws {
        let model = try makeViewModel()
        for type in taskTypes {
            let list = [try task("\(type.rawValue)-1", type: type.rawValue), try task("\(type.rawValue)-2", type: type.rawValue)]
            model.updateTaskListFor(taskType: type, updatedList: list)
        }
        XCTAssertEqual(model.habits.map(\.id), ["habit-1", "habit-2"])
        XCTAssertEqual(model.dailies.map(\.id), ["daily-1", "daily-2"])
        XCTAssertEqual(model.todos.map(\.id), ["todo-1", "todo-2"])
        XCTAssertEqual(model.rewards.map(\.id), ["reward-1", "reward-2"])
        for type in taskTypes {
            XCTAssertEqual(model.taskListFor(taskType: type).map(\.id), ["\(type.rawValue)-1", "\(type.rawValue)-2"])
        }
    }

    func testDismissWithoutHandlerIsSafe() throws {
        let model = try makeViewModel()
        model.dismiss()
        XCTAssertEqual(dismissCount, 1)
        model.onDismiss = nil
        model.dismiss()
        XCTAssertEqual(dismissCount, 1)
    }

    // MARK: Prefilling

    func testConfigureForEditingPrefillsFormAndTasks() throws {
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(model.isEditing)
        XCTAssertEqual(model.name, "Old")
        XCTAssertEqual(model.summary, "Old summary")
        XCTAssertEqual(model.description, "Old notes")
        XCTAssertEqual(model.challengeTag, "old")
        XCTAssertEqual(model.prizeAmount, 7)
        XCTAssertEqual(model.challengeLocation?.id, "party-1")
        XCTAssertEqual(model.challengeLocation?.name, "My Party")
        XCTAssertTrue(model.challengeLocations.contains { $0.id == "party-1" })
        XCTAssertEqual(model.challengeCategories, [.finance], "unknown slugs are dropped")
        XCTAssertTrue(waitUntil { model.habits.count == 1 && model.todos.count == 1 })
        XCTAssertEqual(model.habits.first?.id, "t1")
        XCTAssertEqual(model.todos.first?.id, "t2")
        XCTAssertTrue(model.dailies.isEmpty)
        XCTAssertTrue(model.rewards.isEmpty)
        XCTAssertTrue(model.canSave)
    }

    func testEditingInfoStepAlsoNeedsTags() throws {
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(model.isComplete(step: .info))
        model.challengeCategories = []
        XCTAssertFalse(model.isComplete(step: .info))
        model.challengeCategories = [.finance]
        model.challengeTag = ""
        XCTAssertFalse(model.isComplete(step: .info))
    }

    func testEditingIgnoresPrizeOverBalance() throws {
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 })
        model.prizeAmount = 1000
        XCTAssertTrue(model.canSave, "the prize step is not part of editing")
    }

    func testPrefillReusesKnownLocation() throws {
        let model = try makeViewModel()
        let before = model.challengeLocations.count
        model.configureForCloning(try challenge(#"{"id":"c2","group":{"_id":"\#(Constants.TAVERN_ID)","name":"Tavern"}}"#))
        XCTAssertEqual(model.challengeLocations.count, before)
        XCTAssertEqual(model.challengeLocation?.name, "Public Challenge List")
    }

    func testPrefillWithoutGroupKeepsLocationAndBlanksMissingText() throws {
        let model = try makeViewModel()
        model.name = "typed"
        model.configureForCloning(try challenge(#"{"id":"c2"}"#))
        XCTAssertEqual(model.name, "")
        XCTAssertEqual(model.challengeTag, "")
        XCTAssertEqual(model.prizeAmount, 0)
        XCTAssertEqual(model.challengeLocation?.id, Constants.TAVERN_ID)
        XCTAssertTrue(model.challengeCategories.isEmpty)
    }

    func testConfigureForCloningKeepsCreateSteps() throws {
        let model = try makeViewModel()
        model.configureForCloning(try storeEditableChallenge())
        XCTAssertFalse(model.isEditing)
        XCTAssertEqual(model.steps, [.prize, .info, .tags, .tasks])
        XCTAssertEqual(model.name, "Old")
        XCTAssertTrue(waitUntil { model.habits.count == 1 && model.todos.count == 1 })
    }

    // MARK: Creating

    func testCreateSendsChallengeThenTasksInOrder() throws {
        stub("POST", "challenges", status: 201, data: #"{"id":"new-c","name":"Read more"}"#)
        stub("POST", "tasks/challenge/new-c", data: #"{"id":"x","type":"habit"}"#)
        let model = try makeViewModel()
        try fillValidForm(model)
        model.challengeLocation = ChallengeLocation(id: "party-1", name: "Party")
        model.dailies = [try task(nil, type: "daily", text: "D")]
        model.todos = [try task(nil, type: "todo", text: "T")]
        model.rewards = [try task(nil, type: "reward", text: "R")]

        model.save()
        XCTAssertTrue(model.isSaving)
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })

        let sent = try body(of: "POST challenges")
        XCTAssertEqual(sent["name"] as? String, "Read more")
        XCTAssertEqual(sent["shortName"] as? String, "read")
        XCTAssertEqual(sent["summary"] as? String, "Read every day")
        XCTAssertEqual(sent["description"] as? String, "A long description")
        XCTAssertEqual(sent["prize"] as? Int, 5)
        XCTAssertEqual(sent["group"] as? String, "party-1")
        let slugs = (sent["categories"] as? [[String: Any]])?.compactMap { $0["slug"] as? String }
        XCTAssertEqual(Set(slugs ?? []), ["academics", "self_improvement"])

        let taskPaths = requestedPaths.filter { $0.hasPrefix("POST tasks/") }
        XCTAssertEqual(taskPaths, Array(repeating: "POST tasks/challenge/new-c", count: 4))
        let texts = try requestedPaths.indices.filter { requestedPaths[$0] == "POST tasks/challenge/new-c" }.map { try requestBody($0)["text"] as? String }
        XCTAssertEqual(texts, ["H", "D", "T", "R"])
        XCTAssertTrue(model.isSaving, "stays locked while the form closes")
    }

    func testCreateWithoutTasksStillDismisses() throws {
        stub("POST", "challenges", status: 201, data: #"{"id":"new-c"}"#)
        let model = try makeViewModel()
        try fillValidForm(model)
        model.habits = []
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
        XCTAssertEqual(count("POST tasks/challenge/new-c"), 0)
    }

    func testRejectedCreateUnlocksFormWithoutCreatingTasks() throws {
        stub("POST", "challenges", status: 400, data: "null")
        let model = try makeViewModel()
        try fillValidForm(model)
        model.save()
        XCTAssertTrue(waitUntil { !model.isSaving })
        drain()
        XCTAssertEqual(dismissCount, 0)
        XCTAssertFalse(requestedPaths.contains { $0.hasPrefix("POST tasks/") })

        // the user can try again
        model.save()
        XCTAssertTrue(model.isSaving)
        waitUntil { self.count("POST challenges") == 2 }
        XCTAssertEqual(count("POST challenges"), 2)
    }

    func testDoubleSubmitSendsOneChallenge() throws {
        stub("POST", "challenges", status: 201, data: #"{"id":"new-c"}"#, delay: 0.5)
        stub("POST", "tasks/challenge/new-c", data: #"{"id":"x"}"#)
        let model = try makeViewModel()
        try fillValidForm(model)
        model.save()
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
        drain()
        XCTAssertEqual(count("POST challenges"), 1)
        XCTAssertEqual(count("POST tasks/challenge/new-c"), 1)
        XCTAssertEqual(dismissCount, 1)
    }

    func testFailedTaskCreationStillDismisses() throws {
        // documents current behaviour: task errors are not reported, the challenge exists already
        stub("POST", "challenges", status: 201, data: #"{"id":"new-c"}"#)
        stub("POST", "tasks/challenge/new-c", status: 400, data: "null")
        let model = try makeViewModel()
        try fillValidForm(model)
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
    }

    // MARK: Cloning

    func testCloneSendsFormToCloneEndpoint() throws {
        stub("POST", "challenges/c1/clone", data: #"{"clonedChallenge":{"id":"c-copy"}}"#)
        let model = try makeViewModel()
        model.configureForCloning(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 })
        model.name = "Copy"
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
        let sent = try body(of: "POST challenges/c1/clone")
        XCTAssertEqual(sent["name"] as? String, "Copy")
        XCTAssertEqual(sent["group"] as? String, "party-1")
        XCTAssertEqual(sent["prize"] as? Int, 7)
        XCTAssertNil(sent["id"] as? String, "the clone is a new challenge")
        XCTAssertFalse(requestedPaths.contains { $0.hasPrefix("POST tasks/") }, "the server copies the tasks")
    }

    func testRejectedCloneUnlocksForm() throws {
        stub("POST", "challenges/c1/clone", status: 400, data: "null")
        let model = try makeViewModel()
        model.configureForCloning(try storeEditableChallenge())
        model.save()
        XCTAssertTrue(waitUntil { !model.isSaving })
        XCTAssertEqual(dismissCount, 0)
    }

    // MARK: Editing

    private func stubEditCalls() {
        stub("PUT", "challenges/c1", data: #"{"id":"c1","name":"New"}"#)
        stub("PUT", "tasks/t1", data: #"{"id":"t1","type":"habit"}"#)
        stub("POST", "tasks/challenge/c1", data: #"{"id":"t3","type":"daily"}"#)
        stub("DELETE", "tasks/t2", data: "{}")
        stub("GET", "challenges/c1", data: #"{"id":"c1","name":"New"}"#)
        stub("GET", "tasks/challenge/c1", data: "[]")
    }

    func testEditUpdatesChallengeThenDiffsTasksThenRefreshes() throws {
        stubEditCalls()
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 && model.todos.count == 1 })
        model.name = "New"
        model.todos = []
        model.dailies = [try task(nil, type: "daily", text: "Fresh")]

        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })

        let sent = try body(of: "PUT challenges/c1")
        XCTAssertEqual(sent["id"] as? String, "c1")
        XCTAssertEqual(sent["name"] as? String, "New")
        XCTAssertEqual(sent["shortName"] as? String, "old")
        let order = sent["tasksOrder"] as? [String: [String]]
        XCTAssertEqual(order?["habits"], ["t1"])
        XCTAssertEqual(order?["todos"], [])

        let relevant = requestedPaths.filter { !$0.hasPrefix("GET groups") && !$0.hasPrefix("GET user") }
        XCTAssertEqual(Array(relevant.prefix(4)), ["PUT challenges/c1", "PUT tasks/t1", "POST tasks/challenge/c1", "DELETE tasks/t2"])
        XCTAssertTrue(relevant.contains("GET challenges/c1"))
        XCTAssertEqual(try body(of: "POST tasks/challenge/c1")["text"] as? String, "Fresh")
    }

    func testEditWithoutTaskChangesOnlyUpdatesExisting() throws {
        stubEditCalls()
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 && model.todos.count == 1 })
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
        XCTAssertEqual(count("PUT tasks/t1"), 1)
        XCTAssertEqual(count("PUT tasks/t2"), 1)
        XCTAssertFalse(requestedPaths.contains { $0.hasPrefix("DELETE") || $0.hasPrefix("POST tasks/") })
    }

    func testEditDoubleSubmitUpdatesOnce() throws {
        stubEditCalls()
        stub("PUT", "challenges/c1", data: #"{"id":"c1"}"#, delay: 0.5)
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 })
        model.save()
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
        XCTAssertEqual(count("PUT challenges/c1"), 1)
    }

    func testRejectedEditKeepsFormOpen() throws {
        stubEditCalls()
        stub("PUT", "challenges/c1", status: 400, data: "null")
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 })
        let fetchesBefore = count("GET challenges/c1")
        model.save()
        waitUntil(timeout: 2) { self.dismissCount > 0 || !model.isSaving }
        XCTAssertFalse(requestedPaths.contains("PUT tasks/t1"), "tasks are not touched after a failed update")
        XCTAssertEqual(dismissCount, 0)
        XCTAssertFalse(model.isSaving)
        // The rejected edit was already stored locally, so the server version is fetched back
        XCTAssertTrue(waitUntil { self.count("GET challenges/c1") > fetchesBefore }, "\(requestedPaths)")
    }

    func testEditFinishesWhenTaskAnswersArriveOutOfOrder() throws {
        stubEditCalls()
        stub("PUT", "tasks/t1", data: #"{"id":"t1","type":"habit"}"#, delay: 0.5)
        let model = try makeViewModel()
        model.configureForEditing(try storeEditableChallenge())
        XCTAssertTrue(waitUntil { model.habits.count == 1 && model.todos.count == 1 })
        model.todos = []
        model.dailies = [try task(nil, type: "daily", text: "Fresh")]
        model.save()
        XCTAssertTrue(waitUntil { self.dismissCount == 1 })
        XCTAssertEqual(count("PUT tasks/t1"), 1)
        XCTAssertEqual(count("POST tasks/challenge/c1"), 1)
        XCTAssertEqual(count("DELETE tasks/t2"), 1)
    }
}
