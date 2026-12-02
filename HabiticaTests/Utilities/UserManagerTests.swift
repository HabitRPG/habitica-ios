//
//  UserManagerTests.swift
//  HabiticaTests
//
//  UI is replaced through UserManager's presentation seams, the server by StubURLProtocol.
//

import XCTest
import UserNotifications
import ReactiveSwift
import Habitica_Models
import Habitica_API_Client
import Habitica_Database
@testable import Habitica

class UserManagerTests: RepositoryTestCase {

    private var manager: UserManager!
    private var faintScreens: [FaintViewController] = []
    private var completedQuests: [String] = []
    private var yesterdailies: [[TaskProtocol]] = []
    private var topControllerRequests = 0
    private var topController: UIViewController?

    private var originalQuestStatus = TaskRepository.currentUserQuestStatus
    private var originalQuestKey = TaskRepository.currentQuestKey
    private var originalSoundTheme = SoundManager.shared.currentTheme
    private var originalIsInSetup: Any?

    private let localOffset = -(NSTimeZone.local.secondsFromGMT() / 60)

    override func setUp() {
        // the test host's SceneDelegate starts the shared manager; it would react to users and tasks stored here
        UserManager.shared.stopListening()
        super.setUp()
        originalQuestStatus = TaskRepository.currentUserQuestStatus
        originalQuestKey = TaskRepository.currentQuestKey
        originalSoundTheme = SoundManager.shared.currentTheme
        originalIsInSetup = UserDefaults.standard.object(forKey: "isInSetup")
        UserDefaults.standard.set(false, forKey: "isInSetup")

        faintScreens = []
        completedQuests = []
        yesterdailies = []
        topControllerRequests = 0
        topController = nil

        manager = UserManager()
        manager.presentFaintScreen = { [unowned self] in
            let screen = FaintViewController()
            self.faintScreens.append(screen)
            return screen
        }
        manager.presentQuestCompleted = { [unowned self] in self.completedQuests.append($0) }
        manager.presentYesterdailies = { [unowned self] in self.yesterdailies.append($0) }
        manager.topViewController = { [unowned self] in
            self.topControllerRequests += 1
            return self.topController
        }
        stub("PUT", "user", data: try! userJSON())
        stub("GET", "user", data: try! userJSON())
        stub("POST", "cron")
    }

    override func tearDown() {
        manager.stopListening()
        manager = nil
        faintScreens = []
        drain(0.1)
        TaskRepository.currentUserQuestStatus = originalQuestStatus
        TaskRepository.currentQuestKey = originalQuestKey
        SoundManager.shared.currentTheme = originalSoundTheme
        UserDefaults.standard.set(originalIsInSetup, forKey: "isInSetup")
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        super.tearDown()
    }

    // MARK: Helpers

    /// The fixture user (level 16 wizard, 50 HP, boss quest running) with `edits` applied as key paths,
    /// e.g. ["stats.hp": 0]. NSNull removes the key. Timezone matches the device so no update is sent.
    private func userData(_ edits: [String: Any] = [:]) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try userJSON().utf8)) as? [String: Any])
        json = apply(["preferences.timezoneOffset": localOffset], to: json)
        json = apply(edits, to: json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func makeUser(_ edits: [String: Any] = [:]) throws -> UserProtocol {
        return try JSONDecoder().decode(APIUser.self, from: try userData(edits))
    }

    private func apply(_ edits: [String: Any], to json: [String: Any]) -> [String: Any] {
        var json = json
        for (path, value) in edits {
            json = set(value, at: path.split(separator: ".").map(String.init), in: json)
        }
        return json
    }

    private func set(_ value: Any, at path: [String], in json: [String: Any]) -> [String: Any] {
        var json = json
        guard let key = path.first else { return json }
        if path.count == 1 {
            json[key] = value is NSNull ? nil : value
        } else {
            json[key] = set(value, at: Array(path.dropFirst()), in: json[key] as? [String: Any] ?? [:])
        }
        return json
    }

    private func storeQuests() throws {
        let json = """
        {"quests":{
          "bossQuest":{"key":"bossQuest","text":"Boss","boss":{"name":"B","hp":100,"str":1,"def":1}},
          "collectQuest":{"key":"collectQuest","text":"Collect","collect":{"tracks":{"text":"Tracks","count":5}}},
          "plainQuest":{"key":"plainQuest","text":"Plain"}
        }}
        """
        ContentLocalRepository().save(try JSONDecoder().decode(APIContent.self, from: Data(json.utf8)))
    }

    private func waitFor(_ condition: @autoclosure () -> Bool, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            drain(0.05)
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func updateBodies() throws -> [[String: Any]] {
        return try StubURLProtocol.requests.indices
            .filter { requestedPaths[$0] == "PUT user" }
            .map { try requestBody($0) }
    }

    // MARK: Quest status

    func testNilUserClearsQuestStatus() {
        TaskRepository.currentUserQuestStatus = .questBoss
        TaskRepository.currentQuestKey = "old"
        manager.updateQuestStatus(user: nil)
        XCTAssertEqual(TaskRepository.currentUserQuestStatus, .noQuest)
        XCTAssertNil(TaskRepository.currentQuestKey)
    }

    func testUserWithoutPartyHasNoQuest() throws {
        TaskRepository.currentUserQuestStatus = .questBoss
        manager.updateQuestStatus(user: try makeUser(["party": NSNull()]))
        XCTAssertEqual(TaskRepository.currentUserQuestStatus, .noQuest)
        XCTAssertNil(TaskRepository.currentQuestKey)
    }

    func testEmptyPartyIDHasNoQuest() throws {
        TaskRepository.currentQuestKey = "old"
        manager.updateQuestStatus(user: try makeUser(["party._id": ""]))
        XCTAssertEqual(TaskRepository.currentUserQuestStatus, .noQuest)
        XCTAssertNil(TaskRepository.currentQuestKey)
    }

    func testEmptyQuestKeyHasNoQuest() throws {
        TaskRepository.currentQuestKey = "old"
        manager.updateQuestStatus(user: try makeUser(["party.quest.key": ""]))
        XCTAssertEqual(TaskRepository.currentUserQuestStatus, .noQuest)
        XCTAssertNil(TaskRepository.currentQuestKey)
    }

    func testBossQuestStatus() throws {
        try storeQuests()
        manager.updateQuestStatus(user: try makeUser(["party.quest.key": "bossQuest"]))
        XCTAssertEqual(TaskRepository.currentQuestKey, "bossQuest")
        waitFor(TaskRepository.currentUserQuestStatus == .questBoss)
    }

    func testCollectionQuestStatus() throws {
        try storeQuests()
        manager.updateQuestStatus(user: try makeUser(["party.quest.key": "collectQuest"]))
        XCTAssertEqual(TaskRepository.currentQuestKey, "collectQuest")
        waitFor(TaskRepository.currentUserQuestStatus == .questCollect)
    }

    func testQuestWithoutBossOrCollectionIsUnknown() throws {
        try storeQuests()
        manager.updateQuestStatus(user: try makeUser(["party.quest.key": "plainQuest"]))
        waitFor(TaskRepository.currentUserQuestStatus == .questUnknown)
    }

    func testQuestMissingFromContentIsUnknown() throws {
        TaskRepository.currentUserQuestStatus = .questBoss
        manager.updateQuestStatus(user: try makeUser(["party.quest.key": "notInContent"]))
        XCTAssertEqual(TaskRepository.currentQuestKey, "notInContent")
        waitFor(TaskRepository.currentUserQuestStatus == .questUnknown)
    }

    func testDeletedUserClearsQuestStatusAndIsIgnored() throws {
        UserLocalRepository().save(try JSONDecoder().decode(APIUser.self, from: try userData(["stats.hp": 0])))
        let repository = UserRepository() // getUser() needs its repository alive
        let user = try XCTUnwrap(firstValue(repository.getUser()))
        BaseLocalRepository().clearDatabase()
        XCTAssertFalse(user.isValid)

        TaskRepository.currentQuestKey = "old"
        manager.updateQuestStatus(user: user)
        XCTAssertNil(TaskRepository.currentQuestKey)

        manager.onUserUpdated(user: user)
        drain()
        XCTAssertTrue(faintScreens.isEmpty)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: Fainting

    func testZeroHealthShowsFaintScreenOnce() throws {
        let user = try makeUser(["stats.hp": 0])
        manager.onUserUpdated(user: user)
        XCTAssertEqual(faintScreens.count, 1)
        XCTAssertTrue(manager.faintViewController === faintScreens.first)

        // further updates while the screen is still up must not stack another one
        manager.onUserUpdated(user: user)
        manager.onUserUpdated(user: try makeUser(["stats.hp": -3]))
        XCTAssertEqual(faintScreens.count, 1)
    }

    func testNegativeHealthShowsFaintScreen() throws {
        manager.onUserUpdated(user: try makeUser(["stats.hp": -0.5]))
        XCTAssertEqual(faintScreens.count, 1)
    }

    func testSlightlyPositiveHealthDoesNotFaint() throws {
        manager.onUserUpdated(user: try makeUser(["stats.hp": 0.1]))
        XCTAssertTrue(faintScreens.isEmpty)
        XCTAssertNil(manager.faintViewController)
    }

    func testMissingStatsDoNotFaint() throws {
        let user = try makeUser()
        (user as? APIUser)?.stats = nil
        XCTAssertNil(manager.checkFainting(user: user))
        XCTAssertTrue(faintScreens.isEmpty)
    }

    func testFaintScreenShowsAgainAfterItWasClosed() throws {
        manager.onUserUpdated(user: try makeUser(["stats.hp": 0]))
        XCTAssertEqual(faintScreens.count, 1)
        faintScreens = [] // closed: nothing keeps it alive any more
        XCTAssertNil(manager.faintViewController)

        manager.onUserUpdated(user: try makeUser(["stats.hp": 0]))
        XCTAssertEqual(faintScreens.count, 1)
    }

    func testRevivedUserKeepsCurrentFaintScreen() throws {
        manager.onUserUpdated(user: try makeUser(["stats.hp": 0]))
        let screen = manager.faintViewController
        manager.onUserUpdated(user: try makeUser(["stats.hp": 50]))
        XCTAssertTrue(manager.faintViewController === screen)
        XCTAssertEqual(faintScreens.count, 1)
    }

    // MARK: Class selection

    func testLevelTenWithoutClassShowsClassSelection() throws {
        topController = UIViewController()
        manager.onUserUpdated(user: try makeUser(["stats.lvl": 10, "flags.classSelected": false]))
        XCTAssertEqual(topControllerRequests, 1)
        XCTAssertNotNil(manager.lastClassSelectionDisplayed)
    }

    func testLevelNineDoesNotShowClassSelection() throws {
        topController = UIViewController()
        manager.onUserUpdated(user: try makeUser(["stats.lvl": 9, "flags.classSelected": false]))
        XCTAssertEqual(topControllerRequests, 0)
    }

    func testSelectedClassDoesNotShowClassSelection() throws {
        topController = UIViewController()
        manager.onUserUpdated(user: try makeUser(["stats.lvl": 30, "flags.classSelected": true]))
        XCTAssertEqual(topControllerRequests, 0)
    }

    func testDisabledClassesDoNotShowClassSelection() throws {
        topController = UIViewController()
        manager.onUserUpdated(user: try makeUser(["stats.lvl": 30, "flags.classSelected": false, "preferences.disableClasses": true]))
        XCTAssertEqual(topControllerRequests, 0)
    }

    func testClassSelectionIsNotShownTwiceWithinTenSeconds() throws {
        topController = UIViewController()
        let user = try makeUser(["stats.lvl": 10, "flags.classSelected": false])
        XCTAssertTrue(manager.showClassSelection(user: user))
        XCTAssertFalse(manager.showClassSelection(user: user))
        XCTAssertEqual(topControllerRequests, 1)

        manager.lastClassSelectionDisplayed = Date(timeIntervalSinceNow: -11)
        manager.classSelectionViewController = nil // closed
        XCTAssertTrue(manager.showClassSelection(user: user))
    }

    func testClassSelectionNotShownWhileAlreadyOpen() throws {
        topController = UIViewController()
        let open = StoryboardScene.Settings.classSelectionNavigationController.instantiate().topViewController as? ClassSelectionViewController
        manager.classSelectionViewController = try XCTUnwrap(open)
        XCTAssertFalse(manager.showClassSelection(user: try makeUser()))
        XCTAssertEqual(topControllerRequests, 0)
    }

    func testClassSelectionWithoutTopControllerCanRetryImmediately() throws {
        topController = nil
        let user = try makeUser()
        XCTAssertFalse(manager.showClassSelection(user: user))
        XCTAssertNil(manager.lastClassSelectionDisplayed)
        topController = UIViewController()
        XCTAssertTrue(manager.showClassSelection(user: user))
    }

    // MARK: Quest completion

    func testCompletedQuestIsShownAndCleared() throws {
        manager.handleQuestCompletion(try makeUser(["party.quest.completed": "dilatory"]))
        XCTAssertEqual(completedQuests, ["dilatory"])
        waitForRequests(1)
        let body = try XCTUnwrap(updateBodies().first)
        XCTAssertEqual(body["party.quest.completed"] as? String, "")
    }

    func testCompletedQuestIsNotShownTwiceInARow() throws {
        let user = try makeUser(["party.quest.completed": "dilatory"])
        manager.handleQuestCompletion(user)
        manager.handleQuestCompletion(user)
        XCTAssertEqual(completedQuests, ["dilatory"])

        manager.lastQuestCompletionDisplayed = Date(timeIntervalSinceNow: -361)
        manager.handleQuestCompletion(user)
        XCTAssertEqual(completedQuests, ["dilatory", "dilatory"])
    }

    func testNoCompletedQuestShowsNothing() throws {
        manager.handleQuestCompletion(try makeUser(["party.quest.completed": ""]))
        manager.handleQuestCompletion(try makeUser())
        manager.handleQuestCompletion(try makeUser(["party": NSNull()]))
        drain()
        XCTAssertTrue(completedQuests.isEmpty)
        XCTAssertNil(manager.lastQuestCompletionDisplayed)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: Tutorials

    func testTutorialStepsFollowUser() throws {
        XCTAssertFalse(manager.shouldDisplayTutorialStep(key: "party"), "nothing known yet")
        manager.syncTutorialSteps(from: try makeUser())
        XCTAssertTrue(manager.shouldDisplayTutorialStep(key: "party"))
        XCTAssertFalse(manager.shouldDisplayTutorialStep(key: "habits"))
        XCTAssertFalse(manager.shouldDisplayTutorialStep(key: "unknown"))

        manager.onUserUpdated(user: try makeUser(["flags.tutorial.common.party": true]))
        XCTAssertFalse(manager.shouldDisplayTutorialStep(key: "party"))
    }

    func testMarkTutorialAsSeenSendsUpdate() throws {
        manager.markTutorialAsSeen(type: "ios", key: "addTask")
        waitForRequests(1)
        XCTAssertEqual(try updateBodies().first?["flags.tutorial.ios.addTask"] as? Bool, true)
    }

    // MARK: Account bookkeeping

    func testMatchingTimezoneSendsNothing() throws {
        manager.onUserUpdated(user: try makeUser())
        drain()
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "\(requestedPaths)")
    }

    func testChangedTimezoneIsSent() throws {
        manager.setTimezoneOffset(try makeUser(["preferences.timezoneOffset": localOffset + 60]))
        waitForRequests(1)
        XCTAssertEqual(try updateBodies().first?["preferences.timezoneOffset"] as? Int, localOffset)
    }

    func testWelcomeFlagSetDuringSetup() throws {
        UserDefaults.standard.set(true, forKey: "isInSetup")
        manager.onUserUpdated(user: try makeUser(["flags.welcomed": false]))
        waitForRequests(1)
        XCTAssertEqual(try updateBodies().first?["flags.welcomed"] as? Bool, true)
    }

    func testWelcomeFlagNotSetOutsideSetupOrWhenAlreadyWelcomed() throws {
        manager.onUserUpdated(user: try makeUser(["flags.welcomed": false]))
        UserDefaults.standard.set(true, forKey: "isInSetup")
        manager.onUserUpdated(user: try makeUser(["flags.welcomed": true]))
        drain()
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "\(requestedPaths)")
    }

    // MARK: Logout

    func testUpdatesIgnoredWhileLoggingOut() throws {
        topController = UIViewController()
        manager.prepareForLogout()
        XCTAssertTrue(manager.isLoggingOut)
        manager.onUserUpdated(user: try makeUser([
            "stats.hp": 0, "stats.lvl": 10, "flags.classSelected": false,
            "party.quest.completed": "dilatory", "preferences.timezoneOffset": localOffset + 60
        ]))
        manager.runCron(tasks: [], uncompletedTaskCount: 0)
        drain()
        XCTAssertTrue(faintScreens.isEmpty)
        XCTAssertTrue(completedQuests.isEmpty)
        XCTAssertEqual(topControllerRequests, 0)
        XCTAssertNil(manager.lastYesterdailyDialog)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)

        manager.logoutCompleted()
        XCTAssertFalse(manager.isLoggingOut)
        manager.onUserUpdated(user: try makeUser(["stats.hp": 0]))
        XCTAssertEqual(faintScreens.count, 1)
    }

    // MARK: Cron

    func testCronWithoutMissedDailiesRunsDirectly() {
        manager.runCron(tasks: [], uncompletedTaskCount: 0)
        waitForRequests(1)
        XCTAssertEqual(requestedPaths.first, "POST cron")
        XCTAssertTrue(yesterdailies.isEmpty)
        XCTAssertNotNil(manager.lastYesterdailyDialog)
    }

    func testMissedDailiesShowYesterdailies() {
        let task = TaskRepository().getNewTask()
        task.id = "missed"
        manager.runCron(tasks: [task], uncompletedTaskCount: 1)
        XCTAssertEqual(yesterdailies.count, 1)
        XCTAssertEqual(yesterdailies.first?.first?.id, "missed")
        drain()
        XCTAssertFalse(requestedPaths.contains("POST cron"))
    }

    func testCronDialogOnlyOncePerTenMinutes() {
        manager.runCron(tasks: [], uncompletedTaskCount: 1)
        manager.runCron(tasks: [], uncompletedTaskCount: 1)
        XCTAssertEqual(yesterdailies.count, 1)

        manager.lastYesterdailyDialog = Date(timeIntervalSinceNow: -599)
        manager.runCron(tasks: [], uncompletedTaskCount: 1)
        XCTAssertEqual(yesterdailies.count, 1)

        manager.lastYesterdailyDialog = Date(timeIntervalSinceNow: -601)
        manager.runCron(tasks: [], uncompletedTaskCount: 1)
        XCTAssertEqual(yesterdailies.count, 2)
    }

    private func storeUserNeedingCron(_ needsCron: Bool) throws {
        UserLocalRepository().save(try JSONDecoder().decode(APIUser.self, from: try userData(["needsCron": needsCron])))
    }

    func testListeningShowsOnlyDueOpenPersonalDailies() throws {
        stub("GET", "tasks/user", data: """
        [{"_id":"due","type":"daily","text":"Due","isDue":true,"completed":false},
         {"_id":"done","type":"daily","text":"Done","isDue":true,"completed":true},
         {"_id":"notDue","type":"daily","text":"Not due","isDue":false,"completed":false},
         {"_id":"group","type":"daily","text":"Group","isDue":true,"completed":false,"group":{"id":"g1"}}]
        """)
        try storeUserNeedingCron(true)
        manager.beginListening()
        waitFor(!self.yesterdailies.isEmpty)
        XCTAssertEqual(yesterdailies.first?.compactMap(\.id), ["due"])
        XCTAssertFalse(requestedPaths.contains("POST cron"))
    }

    func testListeningRunsCronWhenNothingWasMissed() throws {
        stub("GET", "tasks/user", data: """
        [{"_id":"done","type":"daily","text":"Done","isDue":true,"completed":true}]
        """)
        try storeUserNeedingCron(true)
        manager.beginListening()
        waitFor(self.requestedPaths.contains("POST cron"))
        XCTAssertTrue(yesterdailies.isEmpty)
        let tasksRequest = try XCTUnwrap(StubURLProtocol.requests.first { StubURLProtocol.apiPath($0) == "tasks/user" })
        XCTAssertTrue(tasksRequest.url?.query?.contains("dueDate=") == true, "asks for yesterday's dailies")
    }

    func testListeningWithoutCronDueDoesNotFetchTasks() throws {
        try storeUserNeedingCron(false)
        manager.beginListening()
        drain(1)
        XCTAssertFalse(requestedPaths.contains("GET tasks/user"))
        XCTAssertTrue(yesterdailies.isEmpty)
    }

    func testListeningPassesUserUpdatesThrough() throws {
        UserLocalRepository().save(try JSONDecoder().decode(APIUser.self, from: try userData(["stats.hp": 0])))
        manager.beginListening()
        waitFor(self.faintScreens.count == 1)
    }

    func testBeginListeningDoesNothingWhileLoggingOut() throws {
        try storeUserNeedingCron(true)
        manager.prepareForLogout()
        manager.beginListening()
        drain(1)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "\(requestedPaths)")
        manager.logoutCompleted()
    }

    // MARK: Reminder notifications

    private let calendar = Calendar(identifier: .gregorian)

    private func storedReminder(taskType: String, taskID: String = "t1", reminderID: String? = "r1", time: Date?, startDate: Date? = nil,
                                completed: Bool = false, isDue: Bool = false, nextDue: [Date] = []) throws -> ReminderProtocol {
        let repository = TaskRepository()
        let task = repository.getNewTask()
        task.id = taskID
        task.type = taskType
        task.text = "Reminder task"
        task.completed = completed
        task.isDue = isDue
        task.nextDue = nextDue
        let reminder = repository.getNewReminder()
        reminder.id = reminderID
        reminder.time = time
        reminder.startDate = startDate
        task.reminders = [reminder]
        // saved as an API task so the reminder gets the owner's userID, which getReminders() filters on
        repository.save(task: APITask(task))
        return try XCTUnwrap(firstValue(repository.getReminders())?.value.first { $0.task?.id == taskID })
    }

    private func key(_ id: String, _ date: Date) -> String {
        let components = calendar.dateComponents([.month, .day], from: date)
        return "task\(id)-\(components.month ?? 0)\(components.day ?? 0)"
    }

    func testFutureTodoReminderIsScheduled() throws {
        let time = Date(timeIntervalSinceNow: 3 * 86400)
        let reminder = try storedReminder(taskType: "todo", time: time)
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [key("r1", time)])
    }

    func testTodoReminderUsesStartDateDay() throws {
        let time = Date(timeIntervalSinceNow: 3 * 86400)
        let start = Date(timeIntervalSinceNow: 5 * 86400)
        let reminder = try storedReminder(taskType: "todo", time: time, startDate: start)
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [key("r1", start)])
    }

    func testPastTodoReminderIsSkipped() throws {
        let reminder = try storedReminder(taskType: "todo", time: Date(timeIntervalSinceNow: -60))
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [])
    }

    func testCompletedTodoReminderIsSkipped() throws {
        let reminder = try storedReminder(taskType: "todo", time: Date(timeIntervalSinceNow: 86400), completed: true)
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [])
    }

    func testTodoReminderWithoutTimeIsSkipped() throws {
        let reminder = try storedReminder(taskType: "todo", time: nil)
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [])
    }

    func testReminderWithoutIDIsSkipped() throws {
        let reminder = try storedReminder(taskType: "todo", reminderID: "", time: Date(timeIntervalSinceNow: 86400))
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [])
    }

    func testReminderWithoutTaskIsSkipped() {
        let reminder = TaskRepository().getNewReminder()
        reminder.id = "r1"
        reminder.time = Date(timeIntervalSinceNow: 86400)
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [])
    }

    func testDailyReminderScheduledOnlyOnDueDays() throws {
        let tomorrow = Date(timeIntervalSinceNow: 86400)
        let inThreeDays = Date(timeIntervalSinceNow: 3 * 86400)
        let reminder = try storedReminder(taskType: "daily", time: tomorrow, nextDue: [tomorrow, inThreeDays])
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 6), [key("r1", tomorrow), key("r1", inThreeDays)])
    }

    func testDailyReminderLimitedToDaysPerReminder() throws {
        let days = (1...6).map { Date(timeIntervalSinceNow: TimeInterval($0 * 86400)) }
        let reminder = try storedReminder(taskType: "daily", time: days[0], nextDue: days)
        XCTAssertEqual(manager.scheduleNotifications(reminder: reminder, daysPerReminder: 2), [key("r1", days[0]), key("r1", days[1])])
    }

    func testCompletedDailyIsNotRemindedToday() throws {
        // time just before midnight so today's slot is still in the future
        let lateTonight = calendar.date(bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()
        try XCTSkipIf(lateTonight < Date(), "too close to midnight")
        let tomorrow = Date(timeIntervalSinceNow: 86400)
        let open = try storedReminder(taskType: "daily", time: lateTonight, isDue: true, nextDue: [tomorrow])
        XCTAssertEqual(manager.scheduleNotifications(reminder: open, daysPerReminder: 1), [key("r1", Date()), key("r1", tomorrow)])

        let done = try storedReminder(taskType: "daily", taskID: "t2", reminderID: "r2", time: lateTonight, completed: true, isDue: true, nextDue: [tomorrow])
        XCTAssertEqual(manager.scheduleNotifications(reminder: done, daysPerReminder: 1), [key("r2", tomorrow)])
    }
}
