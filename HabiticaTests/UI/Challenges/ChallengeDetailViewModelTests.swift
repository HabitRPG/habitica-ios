//
//  ChallengeDetailViewModelTests.swift
//  HabiticaTests
//

import XCTest
import ReactiveSwift
import Habitica_Models
import Habitica_Database
import Habitica_API_Client
@testable import Habitica

private final class RecordingJoinInteractor: JoinChallengeInteractor {
    var challengeIDs: [String?] = []
    override func run(with challenge: ChallengeProtocol) { challengeIDs.append(challenge.id) }
}

private final class RecordingLeaveInteractor: LeaveChallengeInteractor {
    var challengeIDs: [String?] = []
    init() { super.init(presentingViewController: UIViewController()) }
    override func run(with challenge: ChallengeProtocol) { challengeIDs.append(challenge.id) }
}

private final class ConfigurableCell: ResizableTableViewCell, ChallengeConfigurable {
    var configuredWith: (challengeID: String?, userID: String?)?
    func configure(with challenge: ChallengeProtocol, userID: String?) {
        configuredWith = (challenge.id, userID)
    }
}

private final class ResizeDelegate: ResizableTableViewCellDelegate {
    func cellResized() {}
}

class ChallengeDetailViewModelTests: RepositoryTestCase {

    private let local = SocialLocalRepository()
    private var viewModel: ChallengeDetailViewModel?
    private var join: RecordingJoinInteractor!
    private var leave: RecordingLeaveInteractor!

    override func setUp() {
        super.setUp()
        join = RecordingJoinInteractor()
        leave = RecordingLeaveInteractor()
    }

    override func tearDown() {
        viewModel = nil
        drain(0.1)
        super.tearDown()
    }

    // MARK: Helpers

    private func challenge(id: String = "c1", leaderID: String? = "leader-1", notes: String? = nil, categories: [String] = []) throws -> ChallengeProtocol {
        var json: [String: Any] = ["id": id, "name": "Challenge \(id)", "memberCount": 3, "prize": 4]
        if let leaderID = leaderID {
            json["leader"] = ["_id": leaderID, "profile": ["name": "Leader"]]
        }
        if let notes = notes {
            json["description"] = notes
        }
        json["categories"] = categories.map { ["slug": $0, "name": $0] }
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(APIChallenge.self, from: data)
    }

    @discardableResult
    private func storeChallenge(id: String = "c1", leaderID: String? = "leader-1", notes: String? = nil, categories: [String] = []) throws -> ChallengeProtocol {
        let challenge = try self.challenge(id: id, leaderID: leaderID, notes: notes, categories: categories)
        local.save(challenge)
        return challenge
    }

    private func memberJSON(_ id: String) -> String {
        return #"{"id":"\#(id)","_id":"\#(id)","profile":{"name":"Name \#(id)"}}"#
    }

    private func storeMember(_ id: String = "leader-1") throws {
        local.save(try JSONDecoder().decode(APIMember.self, from: Data(memberJSON(id).utf8)))
    }

    private func storeTasks(_ types: [String], challengeID: String = "c1") throws {
        let json = "[" + types.enumerated().map { #"{"_id":"t\#($0.offset)","type":"\#($0.element)","text":"Task \#($0.offset)"}"# }.joined(separator: ",") + "]"
        let tasks = try JSONDecoder().decode([APITask].self, from: Data(json.utf8))
        local.save(challengeID: challengeID, tasks: tasks, order: [:])
    }

    private func makeViewModel(_ challenge: ChallengeProtocol) -> ChallengeDetailViewModel {
        let viewModel = ChallengeDetailViewModel(challenge: challenge)
        viewModel.joinInteractor = join
        viewModel.leaveInteractor = leave
        self.viewModel = viewModel
        return viewModel
    }

    private func makeViewModel(challengeID: String) -> ChallengeDetailViewModel {
        let viewModel = ChallengeDetailViewModel(challengeID: challengeID)
        viewModel.joinInteractor = join
        viewModel.leaveInteractor = leave
        self.viewModel = viewModel
        return viewModel
    }

    /// Runs the main queue until `condition` holds.
    @discardableResult
    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            drain(0.05)
        }
        return condition()
    }

    private func infoItems(_ viewModel: ChallengeDetailViewModel) -> [MultiModelDataSourceItem] {
        return viewModel.infoSectionProperty.value.items ?? []
    }

    private func cta(_ viewModel: ChallengeDetailViewModel, file: StaticString = #filePath, line: UInt = #line) throws -> ChallengeDetailCTAItem {
        XCTAssertTrue(waitUntil { infoItems(viewModel).count >= 3 }, "info section never built", file: file, line: line)
        return try XCTUnwrap(infoItems(viewModel).compactMap { $0 as? ChallengeDetailCTAItem }.first, file: file, line: line)
    }

    /// A loaded detail screen for a stored challenge with stored leader.
    private func loadedViewModel(notes: String? = nil, categories: [String] = [], member: Bool = false) throws -> ChallengeDetailViewModel {
        let challenge = try storeChallenge(notes: notes, categories: categories)
        try storeMember()
        if member {
            local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        }
        let viewModel = makeViewModel(challenge)
        viewModel.viewDidLoad()
        // The section shows up before the leader is loaded, so wait for the creator too
        XCTAssertTrue(waitUntil { creatorItem(viewModel)?.creator != nil })
        return viewModel
    }

    private func creatorItem(_ viewModel: ChallengeDetailViewModel) -> ChallengeDetailCreatorItem? {
        let items = infoItems(viewModel)
        return items.count >= 3 ? items[2] as? ChallengeDetailCreatorItem : nil
    }

    // MARK: Init

    func testInitWithChallengeHandsChallengeToButtonProviders() throws {
        let viewModel = makeViewModel(try challenge())
        XCTAssertEqual(viewModel.challengeID, "c1")
        XCTAssertEqual(viewModel.challengeProperty.value?.id, "c1")
        XCTAssertEqual(viewModel.joinLeaveStyleProvider.challengeProperty.value?.id, "c1")
        XCTAssertEqual(viewModel.publishStyleProvider.challengeProperty.value?.id, "c1")
        XCTAssertEqual(viewModel.participantsStyleProvider.challengeProperty.value?.id, "c1")
        XCTAssertEqual(viewModel.endChallengeStyleProvider.challengeProperty.value?.id, "c1")
    }

    func testInitWithChallengeIDStartsWithoutChallenge() {
        let viewModel = makeViewModel(challengeID: "c1")
        XCTAssertEqual(viewModel.challengeID, "c1")
        XCTAssertNil(viewModel.challengeProperty.value)
        XCTAssertNil(viewModel.joinLeaveStyleProvider.challengeProperty.value)
        XCTAssertNil(viewModel.publishStyleProvider.challengeProperty.value)
        XCTAssertNil(viewModel.participantsStyleProvider.challengeProperty.value)
        XCTAssertNil(viewModel.endChallengeStyleProvider.challengeProperty.value)
        XCTAssertTrue(viewModel.cellModelsProperty.value.isEmpty)
    }

    func testInitRefreshesChallengeAndTasksFromServer() throws {
        _ = makeViewModel(try challenge())
        waitForRequests(2)
        XCTAssertEqual(Set(requestedPaths), ["GET challenges/c1", "GET tasks/challenge/c1"])
    }

    func testInitWithChallengeIDRefreshesThatChallenge() {
        _ = makeViewModel(challengeID: "c2")
        waitForRequests(2)
        XCTAssertTrue(requestedPaths.contains("GET challenges/c2"))
    }

    func testRefreshedChallengeIsStored() throws {
        stub("GET", "challenges/c1", data: #"{"id":"c1","name":"From server","tasksOrder":{}}"#)
        stub("GET", "tasks/challenge/c1", data: #"[{"_id":"t1","type":"habit","text":"Server habit"}]"#)
        _ = makeViewModel(challengeID: "c1")
        waitForRequests(2)
        drain()
        let stored = firstValue(local.getChallenge(challengeID: "c1")) ?? nil
        XCTAssertEqual(stored?.name, "From server")
    }

    // MARK: Info section

    func testInfoSectionForNonMember() throws {
        let viewModel = try loadedViewModel()
        let items = infoItems(viewModel)
        XCTAssertEqual(items.count, 3, "no categories or description without data")
        XCTAssertTrue(items[0] is ChallengeDetailHeaderItem)
        let cta = try XCTUnwrap(items[1] as? ChallengeDetailCTAItem)
        XCTAssertFalse(cta.isParticipating)
        let creator = try XCTUnwrap(items[2] as? ChallengeDetailCreatorItem)
        XCTAssertEqual(creator.creator?.id, "leader-1")
        XCTAssertFalse(creator.isOwner)
        XCTAssertEqual(items.map { $0.cellIdentifier() }, ["challengeDetailHeader", "challengeDetailCTA", "challengeDetailCreator"])
    }

    func testInfoSectionForMemberOffersLeave() throws {
        let viewModel = try loadedViewModel(member: true)
        XCTAssertTrue(waitUntil { (try? self.cta(viewModel).isParticipating) == true })
        XCTAssertNotNil(viewModel.challengeMembershipProperty.value)
    }

    func testInfoSectionShowsCategoriesAndDescription() throws {
        let viewModel = try loadedViewModel(notes: "Some notes", categories: ["health"])
        XCTAssertTrue(waitUntil { infoItems(viewModel).count == 5 })
        let items = infoItems(viewModel)
        XCTAssertTrue(items[3] is ChallengeDetailCategoriesItem)
        XCTAssertTrue(items[4] is ChallengeDetailDescriptionItem)
    }

    func testEmptyDescriptionIsHidden() throws {
        let viewModel = try loadedViewModel(notes: "", categories: [])
        drain()
        XCTAssertEqual(infoItems(viewModel).count, 3)
        XCTAssertFalse(infoItems(viewModel).contains { $0 is ChallengeDetailDescriptionItem })
    }

    func testDescriptionWithoutCategories() throws {
        let viewModel = try loadedViewModel(notes: "notes")
        XCTAssertTrue(waitUntil { infoItems(viewModel).count == 4 })
        XCTAssertTrue(infoItems(viewModel)[3] is ChallengeDetailDescriptionItem)
    }

    func testOwnerIsMarkedOnCreatorItem() throws {
        let challenge = try storeChallenge(leaderID: userID)
        try storeMember(userID)
        let viewModel = makeViewModel(challenge)
        viewModel.viewDidLoad()
        XCTAssertTrue(waitUntil { creatorItem(viewModel)?.creator != nil })
        let creator = try XCTUnwrap(creatorItem(viewModel))
        XCTAssertTrue(creator.isOwner)
        XCTAssertEqual(creator.creator?.id, userID)
    }

    func testUnknownLeaderIsFetchedFromServer() throws {
        // RetrieveMemberCall only uses members/<id> for UUIDs, otherwise members/username/<id>
        let leaderID = "11111111-2222-3333-4444-555555555555"
        let challenge = try storeChallenge(leaderID: leaderID)
        stub("GET", "members/\(leaderID)", data: memberJSON(leaderID))
        let viewModel = makeViewModel(challenge)
        viewModel.viewDidLoad()
        XCTAssertTrue(waitUntil { viewModel.challengeCreatorProperty.value?.id == leaderID })
        XCTAssertTrue(requestedPaths.contains("GET members/\(leaderID)"))
        XCTAssertTrue(waitUntil { infoItems(viewModel).count == 3 })
    }

    func testInfoSectionShownWhenLeaderCannotBeLoaded() throws {
        let leaderID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let challenge = try storeChallenge(leaderID: leaderID)
        stub("GET", "members/\(leaderID)", status: 404, data: "null")
        let viewModel = makeViewModel(challenge)
        viewModel.viewDidLoad()
        waitForRequests(3)
        XCTAssertTrue(requestedPaths.contains("GET members/\(leaderID)"), "\(requestedPaths)")
        XCTAssertTrue(waitUntil(timeout: 1.5) { infoItems(viewModel).count == 3 })
    }

    func testInfoSectionShownForChallengeWithoutLeader() throws {
        let challenge = try storeChallenge(leaderID: nil)
        let viewModel = makeViewModel(challenge)
        viewModel.viewDidLoad()
        XCTAssertTrue(waitUntil(timeout: 1.5) { infoItems(viewModel).count == 3 })
    }

    func testStoredChallengeUpdatesReplaceDisplayedChallenge() throws {
        let viewModel = try loadedViewModel()
        try storeChallenge(notes: "added later")
        XCTAssertTrue(waitUntil { infoItems(viewModel).count == 4 })
        XCTAssertEqual(viewModel.challengeProperty.value?.notes, "added later")
    }

    // MARK: Task sections

    func testTasksAreGroupedByType() throws {
        try storeTasks(["habit", "daily", "todo", "todo", "reward", "habit"])
        let viewModel = try loadedViewModel()
        XCTAssertTrue(waitUntil { viewModel.cellModelsProperty.value.count == 5 })
        let sections = viewModel.cellModelsProperty.value
        XCTAssertEqual(sections.map { $0.title }, [nil, L10n.challengeHabits, L10n.challengeDailies, L10n.challengeTodos, L10n.challengeRewards])
        XCTAssertEqual(sections.map { $0.items?.count ?? 0 }, [3, 2, 1, 2, 1])
        XCTAssertTrue(sections[1].items?.allSatisfy { $0 is ChallengeDetailTaskRowItem } == true)
    }

    func testEmptyTaskTypesAreHidden() throws {
        try storeTasks(["todo"])
        let viewModel = try loadedViewModel()
        XCTAssertTrue(waitUntil { viewModel.cellModelsProperty.value.count == 2 })
        XCTAssertEqual(viewModel.cellModelsProperty.value.map { $0.title }, [nil, L10n.challengeTodos])
    }

    func testOtherChallengesTasksAreNotShown() throws {
        try storeTasks(["habit"], challengeID: "other")
        let viewModel = try loadedViewModel()
        drain()
        XCTAssertEqual(viewModel.cellModelsProperty.value.count, 1)
    }

    func testCellModelsSignalPublishesSections() throws {
        let challenge = try storeChallenge()
        try storeMember()
        try storeTasks(["habit"])
        let viewModel = makeViewModel(challenge)
        var received: [[MultiModelDataSourceSection]] = []
        viewModel.outputs.cellModelsSignal.observeValues { received.append($0) }
        viewModel.inputs.viewDidLoad()
        XCTAssertTrue(waitUntil { received.last?.count == 2 })
    }

    func testChallengeIDInitShowsTasks() throws {
        try storeChallenge()
        try storeMember()
        try storeTasks(["habit"])
        let viewModel = makeViewModel(challengeID: "c1")
        viewModel.viewDidLoad()
        XCTAssertTrue(waitUntil { infoItems(viewModel).count == 3 }, "the challenge itself loads")
        XCTAssertTrue(waitUntil(timeout: 1.5) { viewModel.cellModelsProperty.value.count == 2 })
    }

    // MARK: Missing challenge

    func testMissingChallengeShowsNothing() {
        let viewModel = makeViewModel(challengeID: "missing")
        var received: [[MultiModelDataSourceSection]] = []
        viewModel.cellModelsSignal.observeValues { received.append($0) }
        viewModel.viewDidLoad()
        drain()
        XCTAssertNil(viewModel.challengeProperty.value)
        // sections are combineLatest'ed with info/end, which never emit without a challenge
        XCTAssertTrue(received.isEmpty)
        XCTAssertNil(viewModel.challengeCreatorProperty.value)
    }

    func testEmptyChallengeIDQueriesNothingUseful() {
        let viewModel = makeViewModel(challengeID: "")
        viewModel.viewDidLoad()
        drain()
        XCTAssertNil(viewModel.challengeProperty.value)
        XCTAssertTrue(viewModel.cellModelsProperty.value.isEmpty)
    }

    // MARK: Join / leave via CTA

    func testCTAJoinsWhenNotParticipating() throws {
        let viewModel = try loadedViewModel()
        try cta(viewModel).onTap()
        XCTAssertEqual(join.challengeIDs, ["c1"])
        XCTAssertTrue(leave.challengeIDs.isEmpty)
    }

    func testCTALeavesWhenParticipating() throws {
        let viewModel = try loadedViewModel(member: true)
        XCTAssertTrue(waitUntil { (try? self.cta(viewModel).isParticipating) == true })
        try cta(viewModel).onTap()
        XCTAssertEqual(leave.challengeIDs, ["c1"])
        XCTAssertTrue(join.challengeIDs.isEmpty)
    }

    func testCTADoubleTapRunsJoinTwice() throws {
        // nothing debounces the button; the repository/server must tolerate a second join
        let viewModel = try loadedViewModel()
        let cta = try self.cta(viewModel)
        cta.onTap()
        cta.onTap()
        XCTAssertEqual(join.challengeIDs, ["c1", "c1"])
    }

    func testCTADoesNothingWithoutChallenge() throws {
        let viewModel = try loadedViewModel()
        let cta = try self.cta(viewModel)
        viewModel.challengeProperty.value = nil
        cta.onTap()
        XCTAssertTrue(join.challengeIDs.isEmpty)
        XCTAssertTrue(leave.challengeIDs.isEmpty)
    }

    func testCTADoesNothingWithoutInteractors() throws {
        let viewModel = try loadedViewModel()
        viewModel.joinInteractor = nil
        try cta(viewModel).onTap()
        XCTAssertTrue(join.challengeIDs.isEmpty)
    }

    func testCTAUpdatesAfterJoining() throws {
        let viewModel = try loadedViewModel()
        XCTAssertFalse(try cta(viewModel).isParticipating)
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        XCTAssertTrue(waitUntil { (try? self.cta(viewModel).isParticipating) == true })
    }

    // MARK: Join / leave via style provider button

    func testProviderButtonJoinsNonMember() throws {
        let viewModel = makeViewModel(try challenge())
        viewModel.setChallengeMembership(nil)
        viewModel.joinLeaveStyleProvider.triggerStyle()
        viewModel.joinLeaveStyleProvider.hrpgButtonPressed()
        XCTAssertEqual(join.challengeIDs, ["c1"])
        XCTAssertTrue(leave.challengeIDs.isEmpty)
    }

    func testProviderButtonLeavesForMember() throws {
        let viewModel = makeViewModel(try challenge())
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        let membership = try XCTUnwrap(firstValue(local.getChallengeMembership(userID: userID, challengeID: "c1")) ?? nil)
        viewModel.setChallengeMembership(membership)
        XCTAssertNotNil(viewModel.joinLeaveStyleProvider.challengeMembershipProperty.value)
        viewModel.joinLeaveStyleProvider.triggerStyle()
        viewModel.joinLeaveStyleProvider.hrpgButtonPressed()
        XCTAssertEqual(leave.challengeIDs, ["c1"])
        XCTAssertTrue(join.challengeIDs.isEmpty)
    }

    func testProviderButtonBeforeStyleDoesNothing() throws {
        let viewModel = makeViewModel(try challenge())
        viewModel.joinLeaveStyleProvider.hrpgButtonPressed()
        XCTAssertTrue(join.challengeIDs.isEmpty)
        XCTAssertTrue(leave.challengeIDs.isEmpty)
    }

    func testProviderButtonWithoutChallengeDoesNothing() {
        let viewModel = makeViewModel(challengeID: "c1")
        viewModel.setChallengeMembership(nil)
        viewModel.joinLeaveStyleProvider.triggerStyle()
        viewModel.joinLeaveStyleProvider.hrpgButtonPressed()
        XCTAssertTrue(join.challengeIDs.isEmpty)
        XCTAssertTrue(leave.challengeIDs.isEmpty)
    }

    func testProviderChallengeUpdateReloadsChallenge() throws {
        let viewModel = makeViewModel(try challenge())
        waitForRequests(2)
        viewModel.joinLeaveStyleProvider.challengeUpdatedProperty.value = ()
        waitForRequests(4)
        XCTAssertEqual(requestedPaths.filter { $0 == "GET challenges/c1" }.count, 2)
    }

    // MARK: Propagation

    func testSetChallengeUpdatesProviders() throws {
        let viewModel = makeViewModel(challengeID: "c1")
        viewModel.inputs.setChallenge(try challenge(id: "c9"))
        XCTAssertEqual(viewModel.challengeProperty.value?.id, "c9")
        XCTAssertEqual(viewModel.joinLeaveStyleProvider.challengeProperty.value?.id, "c9")
        XCTAssertEqual(viewModel.publishStyleProvider.challengeProperty.value?.id, "c9")
        XCTAssertEqual(viewModel.participantsStyleProvider.challengeProperty.value?.id, "c9")
        XCTAssertEqual(viewModel.endChallengeStyleProvider.challengeProperty.value?.id, "c9")
        XCTAssertEqual(viewModel.challengeID, "c1", "the id used for loading does not change")
    }

    func testClearingMembershipUpdatesJoinLeaveProvider() throws {
        let viewModel = makeViewModel(try challenge())
        local.joinChallenge(userID: userID, challengeID: "c1", challenge: nil)
        let membership = firstValue(local.getChallengeMembership(userID: userID, challengeID: "c1")) ?? nil
        viewModel.setChallengeMembership(membership)
        XCTAssertNotNil(viewModel.joinLeaveStyleProvider.challengeMembershipProperty.value)
        viewModel.setChallengeMembership(nil)
        XCTAssertNil(viewModel.joinLeaveStyleProvider.challengeMembershipProperty.value)
    }

    // MARK: Outputs

    func testCellResizedAnimatesUpdates() throws {
        let viewModel = makeViewModel(try challenge())
        var count = 0
        viewModel.outputs.animateUpdatesSignal.observeValues { count += 1 }
        viewModel.cellResized()
        viewModel.cellResized()
        XCTAssertEqual(count, 2)
    }

    func testUserPressedOpensProfile() throws {
        let viewModel = makeViewModel(try challenge())
        var next: UIViewController?
        viewModel.outputs.nextViewControllerSignal.observeValues { next = $0 }
        viewModel.userPressed(try JSONDecoder().decode(APIMember.self, from: Data(memberJSON("leader-1").utf8)))
        let profile = try XCTUnwrap(next as? UserProfileViewController)
        XCTAssertEqual(profile.userID, "leader-1")
        XCTAssertEqual(profile.username, "Name leader-1")
    }

    func testMessagePressedOpensModalChat() throws {
        let viewModel = makeViewModel(try challenge())
        var next: UIViewController?
        viewModel.outputs.nextViewControllerSignal.observeValues { next = $0 }
        viewModel.messagePressed(member: try JSONDecoder().decode(APIMember.self, from: Data(memberJSON("leader-1").utf8)))
        let chat = try XCTUnwrap(next as? InboxChatViewController)
        XCTAssertEqual(chat.userID, "leader-1")
        XCTAssertEqual(chat.username, "Name leader-1")
        XCTAssertTrue(chat.isPresentedModally)
    }

    func testViewDidLoadDoesNotReloadTable() throws {
        let viewModel = makeViewModel(try challenge())
        var reloads = 0
        viewModel.outputs.reloadTableSignal.observeValues { reloads += 1 }
        viewModel.viewDidLoad()
        drain()
        XCTAssertEqual(reloads, 0)
    }

    // MARK: Items

    func testSwiftUIItemsConfigureCells() throws {
        let challenge = try self.challenge(notes: "notes", categories: ["health"])
        let task = try JSONDecoder().decode(APITask.self, from: Data(#"{"_id":"t1","type":"habit","text":"Habit"}"#.utf8))
        let member = try JSONDecoder().decode(APIMember.self, from: Data(memberJSON("leader-1").utf8))
        let items: [MultiModelDataSourceItem] = [
            ChallengeDetailHeaderItem(challenge),
            ChallengeDetailCTAItem(isParticipating: true) {},
            ChallengeDetailCTAItem(isParticipating: false) {},
            ChallengeDetailCreatorItem(challenge: challenge, creator: member, isOwner: false, delegate: nil),
            ChallengeDetailCreatorItem(challenge: challenge, creator: nil, isOwner: true, delegate: nil),
            ChallengeDetailCategoriesItem(challenge),
            ChallengeDetailDescriptionItem(challenge),
            ChallengeDetailTaskRowItem(task)
        ]
        for item in items {
            let cell = UITableViewCell()
            item.configureCell(cell, userID: userID)
            XCTAssertNotNil(cell.contentConfiguration, item.cellIdentifier())
            XCTAssertEqual(cell.selectionStyle, .none, item.cellIdentifier())
            XCTAssertEqual(cell.backgroundColor, .clear, item.cellIdentifier())
        }
        XCTAssertEqual(ChallengeDetailTaskRowItem(task).cellIdentifier(), "challengeDetailTaskRow")
    }

    func testChallengeItemConfiguresMatchingCellOnly() throws {
        let challenge = try self.challenge()
        let item = ChallengeMultiModelDataSourceItem<ConfigurableCell>(challenge, identifier: "id")
        let cell = ConfigurableCell()
        item.configureCell(cell, userID: "u1")
        XCTAssertEqual(cell.configuredWith?.challengeID, "c1")
        XCTAssertEqual(cell.configuredWith?.userID, "u1")
        item.configureCell(UITableViewCell(), userID: "u1") // other cell type is ignored
        XCTAssertEqual(item.cellIdentifier(), "id")
        XCTAssertTrue(item.cellClass() == ConfigurableCell.self)
    }

    func testResizableItemSetsDelegate() throws {
        let delegate = ResizeDelegate()
        let item = ChallengeResizableMultiModelDataSourceItem<ConfigurableCell>(try challenge(), resizingDelegate: delegate, identifier: "id")
        let cell = ConfigurableCell()
        item.configureCell(cell, userID: nil)
        XCTAssertTrue(cell.resizingDelegate === delegate)
        XCTAssertEqual(cell.configuredWith?.challengeID, "c1")
        item.configureCell(UITableViewCell(), userID: nil)
    }

    func testLegacyItemsIgnoreUnrelatedCells() throws {
        let challenge = try self.challenge()
        let task = try JSONDecoder().decode(APITask.self, from: Data(#"{"_id":"t1","type":"reward","text":"Reward"}"#.utf8))
        let cell = UITableViewCell()
        ChallengeTaskMultiModelDataSourceItem<HabitTableViewCell>(task, identifier: "habit").configureCell(cell, userID: nil)
        RewardMultiModelDataSourceItem<ChallengeRewardTableViewCell>(task, identifier: "reward").configureCell(cell, userID: nil)
        let creatorItem = ChallengeCreatorMultiModelDataSourceItem(challenge, creator: nil, cellDelegate: viewModelForDelegate(), identifier: "creator")
        creatorItem.configureCell(cell, userID: nil)
        XCTAssertNil(cell.contentConfiguration)
    }

    private func viewModelForDelegate() -> ChallengeDetailViewModel {
        return makeViewModel(challengeID: "c1")
    }
}
