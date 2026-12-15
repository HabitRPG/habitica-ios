//
//  ContentProtocolTests.swift
//  Habitica ModelsTests
//

import XCTest
@testable import Habitica_Models

private class TestHair: HairProtocol {
    var color: String?
    var bangs: Int = 0
    var base: Int = 0
    var beard: Int = 0
    var mustache: Int = 0
    var flower: Int = 0
    var isValid = true
    var isManaged = false
}

private class TestCustomizationSet: CustomizationSetProtocol {
    var key: String?
    var text: String?
    var availableFrom: Date?
    var availableUntil: Date?
    var setPrice: Float = 0
    var setItems: [CustomizationProtocol]?
}

private class TestCustomization: CustomizationProtocol {
    var key: String?
    var type: String?
    var text: String?
    var notes: String?
    var group: String?
    var price: Float = 0
    var set: CustomizationSetProtocol?
    var isValid = true
    var isManaged = false

    init(key: String?, type: String?, group: String? = nil, price: Float = 0) {
        self.key = key
        self.type = type
        self.group = group
        self.price = price
    }
}

private class TestItem: ItemProtocol {
    var key: String?
    var text: String?
    var notes: String?
    var value: Float = 0
    var itemType: String?
    var isSubscriberItem = false
    var eventStart: Date?
    var eventEnd: Date?
    var isValid = true
    var isManaged = false

    init(key: String?, itemType: String?) {
        self.key = key
        self.itemType = itemType
    }
}

private class TestDrop: QuestDropItemProtocol {
    var type: String?
    var key: String?
    var text: String?
    var onlyOwner = false
    var count = 1

    init(type: String?, key: String?) {
        self.type = type
        self.key = key
    }
}

class ContentProtocolTests: XCTestCase {

    private var preferences: TestPreferences!
    private var hair: TestHair!

    override func setUp() {
        super.setUp()
        hair = TestHair()
        hair.color = "red"
        preferences = TestPreferences()
        preferences.hair = hair
        preferences.size = "broad"
    }

    // MARK: CustomizationProtocol image names

    func testImageNameForEachType() {
        XCTAssertEqual(TestCustomization(key: "blue", type: "shirt").imageName(forUserPreferences: preferences), "broad_shirt_blue")
        XCTAssertEqual(TestCustomization(key: "blue", type: "shirt").imageName(forUserPreferences: nil), "slim_shirt_blue")
        XCTAssertEqual(TestCustomization(key: "pale", type: "skin").imageName(forUserPreferences: preferences), "skin_pale")
        XCTAssertEqual(TestCustomization(key: "beach", type: "background").imageName(forUserPreferences: preferences), "icon_background_beach")
        XCTAssertEqual(TestCustomization(key: "red", type: "chair").imageName(forUserPreferences: preferences), "chair_red")
        XCTAssertNil(TestCustomization(key: "x", type: "unknown").imageName(forUserPreferences: preferences))
        XCTAssertNil(TestCustomization(key: nil, type: "skin").imageName(forUserPreferences: preferences))
    }

    func testHairImageNamesUseHairColor() {
        let cases: [(String, String)] = [("bangs", "hair_bangs_2_red"), ("base", "hair_base_2_red"),
                                          ("mustache", "hair_mustache_2_red"), ("beard", "hair_beard_2_red"),
                                          ("flower", "hair_flower_2")]
        for (group, expected) in cases {
            XCTAssertEqual(TestCustomization(key: "2", type: "hair", group: group).imageName(forUserPreferences: preferences), expected, group)
        }
        XCTAssertNil(TestCustomization(key: "2", type: "hair", group: "other").imageName(forUserPreferences: preferences))
        XCTAssertEqual(TestCustomization(key: "2", type: "hair", group: "base").imageName(forUserPreferences: nil), "hair_base_2_")
    }

    func testHairColorUsesCurrentBangsOrFallsBackToOne() {
        let color = TestCustomization(key: "blond", type: "hair", group: "color")
        hair.bangs = 3
        XCTAssertEqual(color.imageName(forUserPreferences: preferences), "hair_bangs_3_blond")
        hair.bangs = 0
        XCTAssertEqual(color.imageName(forUserPreferences: preferences), "hair_bangs_1_blond")
        XCTAssertEqual(color.imageName(forUserPreferences: nil), "hair_bangs_1_blond")
    }

    func testIconName() {
        XCTAssertEqual(TestCustomization(key: "pale", type: "skin").iconName(forUserPreferences: preferences), "icon_skin_pale")
        XCTAssertEqual(TestCustomization(key: "beach", type: "background").iconName(forUserPreferences: preferences), "icon_background_beach")
        XCTAssertEqual(TestCustomization(key: "none", type: "chair").iconName(forUserPreferences: preferences), "head_0")
        XCTAssertNil(TestCustomization(key: "x", type: "unknown").iconName(forUserPreferences: preferences))
    }

    // MARK: CustomizationProtocol purchase and paths

    func testIsPurchasable() {
        let customization = TestCustomization(key: "a", type: "skin", price: 0)
        XCTAssertFalse(customization.isPurchasable)
        customization.price = 2
        XCTAssertTrue(customization.isPurchasable)

        let set = TestCustomizationSet()
        customization.set = set
        XCTAssertTrue(customization.isPurchasable)
        set.key = "incentiveBackgrounds"
        XCTAssertFalse(customization.isPurchasable)
        set.key = "spring2024"
        set.availableFrom = Date().addingTimeInterval(3600)
        XCTAssertFalse(customization.isPurchasable)
        set.availableFrom = Date().addingTimeInterval(-3600)
        set.availableUntil = Date().addingTimeInterval(-60)
        XCTAssertFalse(customization.isPurchasable)
        set.availableUntil = Date().addingTimeInterval(3600)
        XCTAssertTrue(customization.isPurchasable)
    }

    func testPath() {
        XCTAssertEqual(TestCustomization(key: "pale", type: "skin").path, "skin.pale")
        XCTAssertEqual(TestCustomization(key: "2", type: "hair", group: "bangs").path, "hair.bangs.2")
        XCTAssertEqual(TestCustomization(key: nil, type: nil).path, ".")
    }

    func testUserPath() {
        for type in ["shirt", "skin", "background", "chair"] {
            XCTAssertEqual(TestCustomization(key: "a", type: type).userPath, "preferences.\(type)")
        }
        for group in ["bangs", "base", "mustache", "beard", "color", "flower"] {
            XCTAssertEqual(TestCustomization(key: "a", type: "hair", group: group).userPath, "preferences.hair.\(group)")
        }
        XCTAssertEqual(TestCustomization(key: "a", type: "hair", group: "other").userPath, "")
        XCTAssertEqual(TestCustomization(key: "a", type: "animal").userPath, "")
    }

    // MARK: ItemProtocol

    func testItemImageNames() {
        XCTAssertEqual(TestItem(key: "Wolf", itemType: "eggs").imageName, "Pet_Egg_Wolf")
        XCTAssertEqual(TestItem(key: "Meat", itemType: "food").imageName, "Pet_Food_Meat")
        XCTAssertEqual(TestItem(key: "Red", itemType: "hatchingPotions").imageName, "Pet_HatchingPotion_Red")
        XCTAssertEqual(TestItem(key: "dilatory", itemType: "quests").imageName, "inventory_quest_scroll_dilatory")
        XCTAssertEqual(TestItem(key: "snowball", itemType: "special").imageName, "shop_snowball")
        XCTAssertEqual(TestItem(key: "x", itemType: "gear").imageName, "")
        XCTAssertEqual(TestItem(key: "x", itemType: nil).imageName, "")
    }

    func testPresentImageUsesCurrentMonth() {
        let month = Calendar.current.component(.month, from: Date())
        XCTAssertEqual(TestItem(key: "inventory_present", itemType: "special").imageName, String(format: "inventory_present_%02d", month))
    }

    func testItemIsAvailable() {
        let item = TestItem(key: "a", itemType: "eggs")
        XCTAssertTrue(item.isAvailable)
        item.eventStart = Date().addingTimeInterval(-3600)
        XCTAssertTrue(item.isAvailable, "only one bound set means no limit")
        item.eventEnd = Date().addingTimeInterval(3600)
        XCTAssertTrue(item.isAvailable)
        item.eventEnd = Date().addingTimeInterval(-60)
        XCTAssertFalse(item.isAvailable)
        item.eventStart = Date().addingTimeInterval(60)
        item.eventEnd = Date().addingTimeInterval(3600)
        XCTAssertFalse(item.isAvailable)
    }

    // MARK: QuestDropItemProtocol

    func testQuestDropImageNames() {
        let cases: [(String?, String)] = [("quests", "inventory_quest_scroll_k"), ("eggs", "Pet_Egg_k"), ("food", "Pet_Food_k"),
                                          ("hatchingPotions", "Pet_HatchingPotion_k"), ("pets", "stable_Pet-k"),
                                          ("mounts", "Mount_Head_k"), ("gear", "shop_k"), (nil, "shop_k")]
        for (type, expected) in cases {
            XCTAssertEqual(TestDrop(type: type, key: "k").imageName, expected, type ?? "nil")
        }
        XCTAssertEqual(TestDrop(type: "eggs", key: nil).imageName, "Pet_Egg_")
    }
}
