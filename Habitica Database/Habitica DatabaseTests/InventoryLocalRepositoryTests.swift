//
//  InventoryLocalRepositoryTests.swift
//  Habitica DatabaseTests
//

import XCTest
import RealmSwift
import ReactiveSwift
import Habitica_Models
@testable import Habitica_Database

private final class FakeShop: ShopProtocol {
    var identifier: String?
    var text: String?
    var notes: String?
    var imageName: String?
    var categories: [ShopCategoryProtocol] = []
    var hasNew: Bool = false

    init(identifier: String?, text: String? = nil) {
        self.identifier = identifier
        self.text = text
    }
}

private struct FakePinItem: PinResponseItemProtocol {
    var type: String
    var path: String
}

private struct FakePinResponse: PinResponseProtocol {
    var pinnedItems: [PinResponseItemProtocol] = []
    var unpinnedItems: [PinResponseItemProtocol] = []
}

final class InventoryLocalRepositoryTests: XCTestCase {

    private let userID = "user-1"
    private let otherUserID = "user-2"
    private var repository: InventoryLocalRepository!
    private var originalConfiguration: Realm.Configuration!
    // keeps the in-memory realm alive for the whole test
    private var realm: Realm!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfiguration = Realm.Configuration.defaultConfiguration
        var config = Realm.Configuration.defaultConfiguration
        config.inMemoryIdentifier = UUID().uuidString
        Realm.Configuration.defaultConfiguration = config
        realm = try Realm()
        repository = InventoryLocalRepository()
    }

    override func tearDown() {
        repository = nil
        realm = nil
        Realm.Configuration.defaultConfiguration = originalConfiguration
        super.tearDown()
    }

    // MARK: Helpers

    private func add(_ objects: [Object]) {
        try? realm.write { realm.add(objects, update: .modified) }
    }

    private func first<T, E>(_ producer: SignalProducer<T, E>, file: StaticString = #filePath, line: UInt = #line) -> T? {
        let done = expectation(description: "value")
        var result: T?
        let disposable = producer.take(first: 1).start { event in
            switch event {
            case .value(let value): result = value
            case .failed(let error): XCTFail("failed: \(error)", file: file, line: line); done.fulfill()
            case .completed, .interrupted: done.fulfill()
            }
        }
        wait(for: [done], timeout: 5)
        disposable.dispose()
        return result
    }

    private func item<T: RealmItem>(_ item: T, _ key: String, text: String? = nil, start: Date? = nil, end: Date? = nil) -> T {
        item.key = key
        item.text = text ?? key
        item.eventStart = start
        item.eventEnd = end
        return item
    }

    private func gear(_ key: String, text: String? = nil, set: String? = nil, habitClass: String? = nil, released: Bool = true) -> RealmGear {
        let gear = RealmGear()
        gear.key = key
        gear.text = text ?? key
        gear.set = set
        gear.habitClass = habitClass
        gear.released = released
        return gear
    }

    private func ownedItem(_ key: String, type: String, count: Int, userID: String? = nil) -> RealmOwnedItem {
        let owned = RealmOwnedItem()
        owned.userID = userID ?? self.userID
        owned.key = key
        owned.itemType = type
        owned.numberOwned = count
        owned.combinedKey = (owned.userID ?? "") + key + type
        return owned
    }

    private func ownedGear(_ key: String, owned: Bool = true, userID: String? = nil) -> RealmOwnedGear {
        let gear = RealmOwnedGear()
        gear.userID = userID ?? self.userID
        gear.key = key
        gear.isOwned = owned
        gear.combinedKey = (gear.userID ?? "") + key
        return gear
    }

    private func ownedPet(_ key: String, trained: Int) -> RealmOwnedPet {
        let pet = RealmOwnedPet()
        pet.userID = userID
        pet.key = key
        pet.trained = trained
        pet.combinedKey = userID + key
        return pet
    }

    private func userWithMysteryItems(_ items: [String]) -> RealmUser {
        let user = RealmUser()
        user.id = userID
        let purchased = RealmPurchased()
        purchased.id = userID
        let plan = RealmSubscriptionPlan()
        plan.id = userID
        plan.mysteryItems = items
        purchased.realmSubscriptionPlan = plan
        user.realmPurchased = purchased
        return user
    }

    private func pin(_ path: String, type: String = "marketGear", userID: String? = nil) -> RealmInAppReward {
        let reward = RealmInAppReward()
        reward.userID = userID ?? self.userID
        reward.key = String(path.split(separator: ".").last ?? "")
        reward.combinedKey = (reward.userID ?? "") + (reward.key ?? "")
        reward.path = path
        reward.pinType = type
        return reward
    }

    private var currentMonth: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMM"
        return formatter.string(from: Date())
    }

    // MARK: Gear

    func testGetGearReturnsAllSortedByText() {
        add([gear("b", text: "Bravo"), gear("a", text: "Charlie"), gear("c", text: "Alpha")])
        let result = first(repository.getGear())
        XCTAssertEqual(result?.value.map { $0.key }, ["c", "b", "a"])
        XCTAssertEqual(result?.changes?.initial, true)
    }

    func testGetGearFiltersByPredicate() {
        add([gear("w1", habitClass: "warrior"), gear("m1", habitClass: "wizard")])
        let result = first(repository.getGear(predicate: NSPredicate(format: "habitClass == %@", "wizard")))
        XCTAssertEqual(result?.value.map { $0.key }, ["m1"])
    }

    func testGetGearEmptyDatabase() {
        XCTAssertEqual(first(repository.getGear())?.value.count, 0)
    }

    func testGetGearEmitsUpdateWhenGearIsAdded() {
        var emissions: [[String?]] = []
        let updated = expectation(description: "update")
        let disposable = repository.getGear().startWithResult { result in
            guard let value = try? result.get() else { return }
            emissions.append(value.value.map { $0.key })
            if emissions.count == 1 {
                self.add([self.gear("new")])
            } else {
                updated.fulfill()
            }
        }
        wait(for: [updated], timeout: 5)
        disposable.dispose()
        XCTAssertEqual(emissions.first, [])
        XCTAssertEqual(emissions.last, ["new"])
    }

    func testGetOwnedGearOnlyReturnsOwnedGearOfUser() {
        add([ownedGear("a"), ownedGear("b", owned: false), ownedGear("c", userID: otherUserID)])
        XCTAssertEqual(first(repository.getOwnedGear(userID: userID))?.value.map { $0.key }, ["a"])
    }

    func testGetOwnedGearUnknownUserIsEmpty() {
        add([ownedGear("a")])
        XCTAssertEqual(first(repository.getOwnedGear(userID: "nobody"))?.value.count, 0)
    }

    // MARK: Owned items

    func testGetOwnedItemsFiltersByUserCountAndType() {
        add([
            ownedItem("Wolf", type: "eggs", count: 2),
            ownedItem("Meat", type: "food", count: 1),
            ownedItem("Fox", type: "eggs", count: 0),
            ownedItem("Bear", type: "eggs", count: -1),
            ownedItem("Cactus", type: "eggs", count: 5, userID: otherUserID)
        ])
        let eggs = first(repository.getOwnedItems(userID: userID, itemType: "eggs"))?.value
        XCTAssertEqual(eggs?.map { $0.key }, ["Wolf"])
        XCTAssertEqual(eggs?.first?.numberOwned, 2)

        let all = first(repository.getOwnedItems(userID: userID, itemType: nil))?.value
        XCTAssertEqual(Set(all?.compactMap { $0.key } ?? []), ["Wolf", "Meat"])
    }

    func testGetOwnedItemsUnknownTypeIsEmpty() {
        add([ownedItem("Wolf", type: "eggs", count: 2)])
        XCTAssertEqual(first(repository.getOwnedItems(userID: userID, itemType: "unknown"))?.value.count, 0)
    }

    // MARK: Content items

    func testGetItemsByKeysReturnsEachTypeFilteredAndSorted() {
        add([
            item(RealmEgg(), "Wolf", text: "Wolf"), item(RealmEgg(), "Bear", text: "Bear"), item(RealmEgg(), "Fox"),
            item(RealmFood(), "Meat"),
            item(RealmHatchingPotion(), "Red"),
            item(RealmSpecialItem(), "snowball"),
            item(RealmQuest(), "dilatory")
        ])
        let keys: [ItemType: [String]] = [
            .eggs: ["Wolf", "Bear", "Unknown"],
            .food: ["Meat"],
            .hatchingPotions: ["Red"],
            .special: ["snowball"],
            .quests: ["dilatory"]
        ]
        let result = first(repository.getItems(keys: keys))
        XCTAssertEqual(result?.0.value.map { $0.key }, ["Bear", "Wolf"])
        XCTAssertEqual(result?.1.value.map { $0.key }, ["Meat"])
        XCTAssertEqual(result?.2.value.map { $0.key }, ["Red"])
        XCTAssertEqual(result?.3.value.map { $0.key }, ["snowball"])
        XCTAssertEqual(result?.4.value.map { $0.key }, ["dilatory"])
    }

    func testGetItemsByKeysWithMissingTypesReturnsEmptyLists() {
        add([item(RealmEgg(), "Wolf"), item(RealmFood(), "Meat")])
        let result = first(repository.getItems(keys: [:]))
        XCTAssertEqual(result?.0.value.count, 0)
        XCTAssertEqual(result?.1.value.count, 0)
        XCTAssertEqual(result?.2.value.count, 0)
        XCTAssertEqual(result?.3.value.count, 0)
        XCTAssertEqual(result?.4.value.count, 0)
    }

    func testGetItemsByType() {
        add([
            item(RealmEgg(), "Wolf"),
            item(RealmFood(), "Meat"),
            item(RealmHatchingPotion(), "Red"),
            item(RealmSpecialItem(), "snowball")
        ])
        XCTAssertEqual(first(repository.getItems(type: .eggs))?.value.map { $0.key }, ["Wolf"])
        XCTAssertEqual(first(repository.getItems(type: .food))?.value.map { $0.key }, ["Meat"])
        XCTAssertEqual(first(repository.getItems(type: .hatchingPotions))?.value.map { $0.key }, ["Red"])
        XCTAssertEqual(first(repository.getItems(type: .special))?.value.map { $0.key }, ["snowball"])
    }

    func testGetItemsByTypeQuestsCompletesEmpty() {
        add([item(RealmQuest(), "dilatory")])
        XCTAssertNil(first(repository.getItems(type: .quests)))
    }

    func testGetSpecialItemsAndFoodFilterByKeys() {
        add([item(RealmSpecialItem(), "b"), item(RealmSpecialItem(), "a"), item(RealmSpecialItem(), "c"),
             item(RealmFood(), "Meat"), item(RealmFood(), "Milk")])
        XCTAssertEqual(first(repository.getSpecialItems(keys: ["b", "a", "missing"]))?.value.map { $0.key }, ["a", "b"])
        XCTAssertEqual(first(repository.getSpecialItems(keys: []))?.value.count, 0)
        XCTAssertEqual(first(repository.getFood(keys: ["Milk"]))?.value.map { $0.key }, ["Milk"])
    }

    func testGetQuestByKey() {
        add([item(RealmQuest(), "dilatory")])
        XCTAssertEqual(first(repository.getQuest(key: "dilatory"))??.key, "dilatory")
        XCTAssertNil(first(repository.getQuest(key: "unknown")) ?? nil)
    }

    func testGetQuestsByKeys() {
        add([item(RealmQuest(), "a"), item(RealmQuest(), "b")])
        XCTAssertEqual(Set(first(repository.getQuests(keys: ["a", "b", "x"]))?.value.compactMap { $0.key } ?? []), ["a", "b"])
    }

    func testGetCurrentTimeLimitedItemsOnlyReturnsRunningEvents() {
        let past = Date().addingTimeInterval(-3600)
        let future = Date().addingTimeInterval(3600)
        add([
            item(RealmEgg(), "egg-now", start: past, end: future),
            item(RealmEgg(), "egg-ended", start: past.addingTimeInterval(-3600), end: past),
            item(RealmEgg(), "egg-later", start: future, end: future.addingTimeInterval(3600)),
            item(RealmEgg(), "egg-nodates"),
            item(RealmFood(), "food-now", start: past, end: future),
            item(RealmHatchingPotion(), "potion-now", start: past, end: future),
            item(RealmSpecialItem(), "special-now", start: past, end: future),
            item(RealmQuest(), "quest-now", start: past, end: future)
        ])
        let result = first(repository.getCurrentTimeLimitedItems())
        XCTAssertEqual(Set(result?.compactMap { $0.key } ?? []), ["egg-now", "food-now", "potion-now", "special-now", "quest-now"])
    }

    // MARK: Shops

    func testSaveShopAndRead() {
        repository.save(shop: FakeShop(identifier: "market", text: "Market"))
        XCTAssertEqual(first(repository.getShop(identifier: "market"))??.text, "Market")
        XCTAssertNil(first(repository.getShop(identifier: "missing")) ?? nil)
    }

    func testSaveRealmShopDirectly() {
        let shop = RealmShop()
        shop.identifier = "seasonal"
        shop.text = "Seasonal"
        repository.save(shop: shop)
        XCTAssertEqual(first(repository.getShop(identifier: "seasonal"))??.text, "Seasonal")
    }

    func testSaveShopTwiceUpdatesInsteadOfDuplicating() {
        repository.save(shop: FakeShop(identifier: "market", text: "Old"))
        repository.save(shop: FakeShop(identifier: "market", text: "New"))
        realm.refresh()
        XCTAssertEqual(realm.objects(RealmShop.self).count, 1)
        XCTAssertEqual(first(repository.getShop(identifier: "market"))??.text, "New")
    }

    func testGetShopsExcludesMarketGear() {
        repository.save(shop: FakeShop(identifier: "market"))
        repository.save(shop: FakeShop(identifier: "market-gear"))
        repository.save(shop: FakeShop(identifier: "questShop"))
        XCTAssertEqual(Set(first(repository.getShops())?.value.compactMap { $0.identifier } ?? []), ["market", "questShop"])
    }

    // MARK: Feeding

    func testUpdatePetTrainedSetsTrainedAndConsumesFood() {
        add([ownedPet("Wolf-Base", trained: 5), ownedItem("Meat", type: "food", count: 3)])
        repository.updatePetTrained(userID: userID, key: "Wolf-Base", trained: 10, consumedFood: "Meat")
        realm.refresh()
        XCTAssertEqual(realm.object(ofType: RealmOwnedPet.self, forPrimaryKey: userID + "Wolf-Base")?.trained, 10)
        XCTAssertEqual(realm.object(ofType: RealmOwnedItem.self, forPrimaryKey: userID + "Meat" + "food")?.numberOwned, 2)
        XCTAssertEqual(realm.objects(RealmOwnedMount.self).count, 0)
    }

    func testUpdatePetTrainedToMountCreatesOwnedMount() {
        add([ownedPet("Wolf-Base", trained: 45), ownedItem("Meat", type: "food", count: 1)])
        repository.updatePetTrained(userID: userID, key: "Wolf-Base", trained: -1, consumedFood: "Meat")
        realm.refresh()
        XCTAssertEqual(realm.object(ofType: RealmOwnedPet.self, forPrimaryKey: userID + "Wolf-Base")?.trained, -1)
        let mount = realm.object(ofType: RealmOwnedMount.self, forPrimaryKey: userID + "Wolf-Base")
        XCTAssertEqual(mount?.owned, true)
        XCTAssertEqual(mount?.userID, userID)
        XCTAssertEqual(first(repository.getOwnedItems(userID: userID, itemType: "food"))?.value.count, 0)
    }

    func testUpdatePetTrainedTwiceToMountKeepsSingleMount() {
        add([ownedPet("Wolf-Base", trained: 45)])
        repository.updatePetTrained(userID: userID, key: "Wolf-Base", trained: -1, consumedFood: "Meat")
        repository.updatePetTrained(userID: userID, key: "Wolf-Base", trained: -1, consumedFood: "Meat")
        realm.refresh()
        XCTAssertEqual(realm.objects(RealmOwnedMount.self).count, 1)
    }

    func testUpdatePetTrainedWithoutLocalPetOrFoodDoesNotCrash() {
        repository.updatePetTrained(userID: userID, key: "Unknown-Pet", trained: 5, consumedFood: "Unknown")
        realm.refresh()
        XCTAssertEqual(realm.objects(RealmOwnedPet.self).count, 0)
        XCTAssertEqual(realm.objects(RealmOwnedItem.self).count, 0)
    }

    func testUpdatePetTrainedOnlyTouchesGivenUser() {
        let otherPet = ownedPet("Wolf-Base", trained: 5)
        otherPet.userID = otherUserID
        otherPet.combinedKey = otherUserID + "Wolf-Base"
        add([otherPet, ownedItem("Meat", type: "food", count: 3, userID: otherUserID)])
        repository.updatePetTrained(userID: userID, key: "Wolf-Base", trained: 10, consumedFood: "Meat")
        realm.refresh()
        XCTAssertEqual(realm.object(ofType: RealmOwnedPet.self, forPrimaryKey: otherUserID + "Wolf-Base")?.trained, 5)
        XCTAssertEqual(realm.object(ofType: RealmOwnedItem.self, forPrimaryKey: otherUserID + "Meat" + "food")?.numberOwned, 3)
    }

    // MARK: Mystery items

    func testReceiveMysteryItemAddsGearAndRemovesFromMysteryItems() {
        add([userWithMysteryItems(["head_mystery_201801", "armor_mystery_201801"])])
        repository.receiveMysteryItem(userID: userID, key: "armor_mystery_201801")
        realm.refresh()
        XCTAssertEqual(first(repository.getOwnedGear(userID: userID))?.value.map { $0.key }, ["armor_mystery_201801"])
        XCTAssertEqual(realm.object(ofType: RealmUser.self, forPrimaryKey: userID)?.purchased?.subscriptionPlan?.mysteryItems, ["head_mystery_201801"])
    }

    func testReceiveMysteryItemWithoutUserStillAddsGear() {
        repository.receiveMysteryItem(userID: userID, key: "head_mystery_201801")
        XCTAssertEqual(first(repository.getOwnedGear(userID: userID))?.value.map { $0.key }, ["head_mystery_201801"])
    }

    func testReceiveTwoMysteryItemsOwnsBoth() {
        add([userWithMysteryItems(["a_mystery", "b_mystery"])])
        repository.receiveMysteryItem(userID: userID, key: "a_mystery")
        repository.receiveMysteryItem(userID: userID, key: "b_mystery")
        XCTAssertEqual(Set(first(repository.getOwnedGear(userID: userID))?.value.compactMap { $0.key } ?? []), ["a_mystery", "b_mystery"])
    }

    func testReceiveMysteryItemUsesSameKeyAsSyncedGear() {
        add([userWithMysteryItems(["a_mystery"])])
        repository.receiveMysteryItem(userID: userID, key: "a_mystery")
        realm.refresh()
        XCTAssertNotNil(realm.object(ofType: RealmOwnedGear.self, forPrimaryKey: userID + "a_mystery"))
    }

    func testReceiveMysteryItemNotInListKeepsOtherItems() {
        add([userWithMysteryItems(["head_mystery_201801"])])
        repository.receiveMysteryItem(userID: userID, key: "not_in_list")
        realm.refresh()
        XCTAssertEqual(realm.object(ofType: RealmUser.self, forPrimaryKey: userID)?.purchased?.subscriptionPlan?.mysteryItems, ["head_mystery_201801"])
    }

    func testReceiveMysteryItemRemovesLegacyRowWithoutKey() {
        let legacy = RealmOwnedGear()
        legacy.key = "a_mystery"
        legacy.userID = userID
        legacy.isOwned = true
        add([userWithMysteryItems(["b_mystery"]), legacy])
        repository.receiveMysteryItem(userID: userID, key: "b_mystery")
        realm.refresh()
        XCTAssertNil(realm.object(ofType: RealmOwnedGear.self, forPrimaryKey: nil as String?))
        XCTAssertEqual(first(repository.getOwnedGear(userID: userID))?.value.map { $0.key }, ["b_mystery"])
    }

    func testReceiveMysteryItemWithEmptyListDoesNotCrash() {
        add([userWithMysteryItems([])])
        repository.receiveMysteryItem(userID: userID, key: "head_mystery_201801")
        realm.refresh()
        XCTAssertEqual(first(repository.getOwnedGear(userID: userID))?.value.map { $0.key }, ["head_mystery_201801"])
        XCTAssertEqual(realm.object(ofType: RealmUser.self, forPrimaryKey: userID)?.purchased?.subscriptionPlan?.mysteryItems.count, 0)
    }

    func testGetLatestMysteryGearMatchesCurrentMonth() {
        let month = currentMonth
        add([
            gear("armor_mystery_\(month)", set: "mystery-\(month)"),
            gear("armor_mystery_201801", set: "mystery-201801"),
            gear("armor_warrior_1", set: "warrior-1")
        ])
        XCTAssertEqual(first(repository.getLatestMysteryGear())??.key, "armor_mystery_\(month)")
    }

    func testGetLatestMysteryGearNilWithoutCurrentMonth() {
        add([gear("armor_mystery_201801", set: "mystery-201801")])
        XCTAssertNil(first(repository.getLatestMysteryGear()) ?? nil)
    }

    func testGetLatestMysteryGearSet() {
        let month = currentMonth
        let current = RealmGearSet()
        current.key = month
        let old = RealmGearSet()
        old.key = "201801"
        add([current, old])
        XCTAssertEqual(first(repository.getLatestMysteryGearSet())??.key, month)
    }

    func testGetLatestMysteryGearSetNilWhenMissing() {
        let old = RealmGearSet()
        old.key = "201801"
        add([old])
        XCTAssertNil(first(repository.getLatestMysteryGearSet()) ?? nil)
    }

    // MARK: Armoire

    func testArmoireRemainingCountExcludesOwnedAndUnreleased() {
        add([
            gear("armoire_a", habitClass: "armoire"),
            gear("armoire_b", habitClass: "armoire"),
            gear("armoire_unreleased", habitClass: "armoire", released: false),
            gear("warrior_a", habitClass: "warrior"),
            ownedGear("armoire_a"),
            ownedGear("armoire_b", owned: false)
        ])
        XCTAssertEqual(first(repository.getArmoireRemainingCount(userID: userID))?.value.map { $0.key }, ["armoire_b"])
    }

    func testArmoireRemainingCountIgnoresOtherUsersGear() {
        add([gear("armoire_a", habitClass: "armoire"), ownedGear("armoire_a", userID: otherUserID)])
        XCTAssertEqual(first(repository.getArmoireRemainingCount(userID: userID))?.value.map { $0.key }, ["armoire_a"])
    }

    // MARK: Pinned items

    func testUpdatePinnedItemsAddsNewAndRemovesStale() {
        add([pin("gear.flat.keep"), pin("gear.flat.stale"), pin("gear.flat.unpinned"), pin("gear.flat.other", userID: otherUserID)])
        let response = FakePinResponse(
            pinnedItems: [FakePinItem(type: "marketGear", path: "gear.flat.keep"), FakePinItem(type: "eggs", path: "eggs.Wolf")],
            unpinnedItems: [FakePinItem(type: "marketGear", path: "gear.flat.unpinned")])
        repository.updatePinnedItems(userID: userID, pinResponse: response)
        realm.refresh()
        let mine = realm.objects(RealmInAppReward.self).filter("userID == %@", userID)
        XCTAssertEqual(Set(mine.compactMap { $0.path }), ["gear.flat.keep", "eggs.Wolf"])
        let wolf = realm.object(ofType: RealmInAppReward.self, forPrimaryKey: userID + "Wolf")
        XCTAssertEqual(wolf?.key, "Wolf")
        XCTAssertEqual(wolf?.pinType, "eggs")
        XCTAssertNotNil(realm.object(ofType: RealmInAppReward.self, forPrimaryKey: otherUserID + "other"))
    }

    func testUpdatePinnedItemsSameTypeChangeReplacesPin() {
        add([pin("gear.flat.x", type: "marketGear")])
        let response = FakePinResponse(pinnedItems: [FakePinItem(type: "gear", path: "gear.flat.x")])
        repository.updatePinnedItems(userID: userID, pinResponse: response)
        realm.refresh()
        let pins = realm.objects(RealmInAppReward.self)
        XCTAssertEqual(pins.count, 1)
        XCTAssertEqual(pins.first?.pinType, "gear")
    }

    func testUpdatePinnedItemsTwiceIsIdempotent() {
        let response = FakePinResponse(pinnedItems: [FakePinItem(type: "eggs", path: "eggs.Wolf"), FakePinItem(type: "armoire", path: "armoire")])
        repository.updatePinnedItems(userID: userID, pinResponse: response)
        repository.updatePinnedItems(userID: userID, pinResponse: response)
        realm.refresh()
        XCTAssertEqual(realm.objects(RealmInAppReward.self).count, 2)
        // a path without dots uses the whole path as key
        XCTAssertNotNil(realm.object(ofType: RealmInAppReward.self, forPrimaryKey: userID + "armoire"))
    }

    func testUpdatePinnedItemsCollidingKeysDoNotThrow() {
        // both paths end in "Wolf", so both map to the same primary key
        let response = FakePinResponse(pinnedItems: [FakePinItem(type: "eggs", path: "eggs.Wolf"), FakePinItem(type: "hatchingPotions", path: "hatchingPotions.Wolf")])
        repository.updatePinnedItems(userID: userID, pinResponse: response)
        realm.refresh()
        XCTAssertEqual(realm.objects(RealmInAppReward.self).count, 1)
    }

    func testUpdatePinnedItemsEmptyResponseRemovesAllOfUser() {
        add([pin("gear.flat.a"), pin("gear.flat.b"), pin("gear.flat.c", userID: otherUserID)])
        repository.updatePinnedItems(userID: userID, pinResponse: FakePinResponse())
        realm.refresh()
        XCTAssertEqual(realm.objects(RealmInAppReward.self).compactMap { $0.userID }, [otherUserID])
    }

    func testGetNewInAppRewardIsUnmanaged() {
        let reward = repository.getNewInAppReward()
        XCTAssertTrue(reward is RealmInAppReward)
        XCTAssertNil((reward as? RealmInAppReward)?.realm)
    }

    // MARK: Inherited content saving

    func testClearDatabaseRemovesInventory() {
        add([gear("a"), ownedItem("Meat", type: "food", count: 1)])
        repository.clearDatabase()
        realm.refresh()
        XCTAssertTrue(realm.isEmpty)
    }
}
