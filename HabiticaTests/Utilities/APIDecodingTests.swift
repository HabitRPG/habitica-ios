//
//  APIDecodingTests.swift
//  HabiticaTests
//

import XCTest
import Habitica_Models
@testable import Habitica_API_Client

class APIDecodingTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(json.utf8))
    }

    // MARK: APINotification

    func testNotificationUnknownTypeIsGeneric() throws {
        let notification = try decode(APINotification.self, #"{"id":"n1","type":"SOMETHING_NEW","seen":true}"#)
        XCTAssertEqual(notification.id, "n1")
        XCTAssertEqual(notification.type, .generic)
        XCTAssertTrue(notification.seen)
    }

    func testNotificationMissingFieldsUseDefaults() throws {
        let notification = try decode(APINotification.self, "{}")
        XCTAssertEqual(notification.id, "")
        XCTAssertEqual(notification.type, .generic)
        XCTAssertFalse(notification.seen)
    }

    func testNewChatNotification() throws {
        let notification = try decode(APINotification.self, #"{"id":"n","type":"NEW_CHAT_MESSAGE","data":{"group":{"id":"g1","name":"Party"}}}"#)
        XCTAssertEqual(notification.type, .newChatMessage)
        XCTAssertEqual(notification.groupID, "g1")
        XCTAssertEqual(notification.groupName, "Party")
    }

    func testNewStuffAndStatsAndFirstDrop() throws {
        XCTAssertEqual(try decode(APINotification.self, #"{"type":"NEW_STUFF","data":{"title":"Bailey"}}"#).title, "Bailey")
        XCTAssertEqual(try decode(APINotification.self, #"{"type":"UNALLOCATED_STATS_POINTS","data":{"points":4}}"#).points, 4)
        XCTAssertEqual(try decode(APINotification.self, #"{"type":"UNALLOCATED_STATS_POINTS"}"#).points, 0)
        let drop = try decode(APINotification.self, #"{"type":"FIRST_DROPS","data":{"egg":"Wolf","hatchingPotion":"Red"}}"#)
        XCTAssertEqual(drop.type, .firstDrop)
        XCTAssertEqual(drop.egg, "Wolf")
        XCTAssertEqual(drop.hatchingPotion, "Red")
    }

    func testLoginIncentiveAlsoReadsAchievementData() throws {
        let json = #"{"type":"LOGIN_INCENTIVE","data":{"message":"Hi","rewardKey":["a","b"],"rewardText":"Stuff","nextRewardAt":7,"achievement":"login","count":3}}"#
        let notification = try decode(APINotification.self, json)
        XCTAssertEqual(notification.type, .loginIncentive)
        XCTAssertEqual(notification.notificationMessage, "Hi")
        XCTAssertEqual(notification.rewardKey, ["a", "b"])
        XCTAssertEqual(notification.rewardText, "Stuff")
        XCTAssertEqual(notification.nextRewardAt, 7)
        XCTAssertEqual(notification.achievementKey, "login")
        XCTAssertEqual(notification.achievementCount, 3)
    }

    func testItemReceivedNotification() throws {
        let json = #"{"type":"ITEM_RECEIVED","data":{"title":"T","icon":"i","destination":"/inventory","text":"body"}}"#
        let notification = try decode(APINotification.self, json)
        XCTAssertEqual(notification.title, "T")
        XCTAssertEqual(notification.message, "body")
        XCTAssertEqual(notification.icon, "i")
        XCTAssertEqual(notification.openDestination, "/inventory")
    }

    func testCardReceivedNotification() throws {
        let notification = try decode(APINotification.self, #"{"type":"CARD_RECEIVED","data":{"card":"greeting","from":{"id":"u1","name":"Sender"}}}"#)
        XCTAssertEqual(notification.cardKey, "greeting")
        XCTAssertEqual(notification.cardSenderID, "u1")
        XCTAssertEqual(notification.cardSenderName, "Sender")
    }

    func testGroupTaskNotifications() throws {
        for type in ["GROUP_TASK_APPROVAL", "GROUP_TASK_APPROVED", "GROUP_TASK_ASSIGNED", "GROUP_TASK_CLAIMED", "GROUP_TASK_NEEDS_WORK"] {
            let notification = try decode(APINotification.self, #"{"type":"\#(type)","data":{"message":"Do it","groupId":"g9"}}"#)
            XCTAssertTrue(notification.type.isGroupPlan, type)
            XCTAssertEqual(notification.notificationMessage, "Do it", type)
            XCTAssertEqual(notification.groupID, "g9", type)
        }
    }

    func testAchievementNotification() throws {
        let json = #"{"type":"ACHIEVEMENT_PARTY_UP","data":{"achievement":"partyUp","message":"Yay","modalText":"Modal","icon":"ic"}}"#
        let notification = try decode(APINotification.self, json)
        XCTAssertEqual(notification.type, .achievementPartyUp)
        XCTAssertEqual(notification.achievementKey, "partyUp")
        XCTAssertEqual(notification.achievementMessage, "Yay")
        XCTAssertEqual(notification.achievementModalText, "Modal")
        XCTAssertEqual(notification.achievementIcon, "ic")
        XCTAssertEqual(notification.achievementCount, 0)
    }

    func testMalformedDataDoesNotFailDecoding() throws {
        let notification = try decode(APINotification.self, #"{"type":"NEW_CHAT_MESSAGE","data":"oops"}"#)
        XCTAssertNil(notification.groupID)
    }

    // MARK: APIInAppReward

    func testInAppRewardDecoding() throws {
        let json = """
        {"key":"wolf","currency":"gems","locked":true,"path":"eggs.Wolf","pinType":"eggs","purchaseType":"eggs",
         "class":"shop_sprite Pet_Egg_Wolf","text":"Wolf","notes":"n","type":"eggs","value":3,
         "unlockCondition":{"condition":"party invite","incentiveThreshold":7,"text":"Invite"},
         "previous":"prev","level":10,"event":{"start":"2026-01-01T00:00:00Z","end":"2026-02-01T00:00:00Z"},
         "end":"2026-03-01T00:00:00Z","klass":"special","specialClass":"wizard"}
        """
        let reward = try decode(APIInAppReward.self, json)
        XCTAssertEqual(reward.key, "wolf")
        XCTAssertEqual(reward.currency, "gems")
        XCTAssertTrue(reward.locked)
        XCTAssertEqual(reward.imageName, "Pet_Egg_Wolf", "sprite class prefix is stripped")
        XCTAssertEqual(reward.value, 3)
        XCTAssertEqual(reward.unlockConditionReason, "party invite", "falls back to condition")
        XCTAssertEqual(reward.unlockConditionIncentiveThreshold, 7)
        XCTAssertEqual(reward.unlockConditionText, "Invite")
        XCTAssertEqual(reward.level, 10)
        XCTAssertNotNil(reward.eventStart)
        XCTAssertNotNil(reward.eventEnd)
        XCTAssertNotNil(reward.endDate)
        XCTAssertEqual(reward.availableUntil(), reward.endDate)
        XCTAssertEqual(reward.actualClass, "wizard")
    }

    func testInAppRewardDefaultsAndHelpers() throws {
        let reward = try decode(APIInAppReward.self, #"{"class":"background_beach","purchaseType":"customization","klass":"warrior"}"#)
        XCTAssertFalse(reward.locked)
        XCTAssertEqual(reward.value, 0)
        XCTAssertEqual(reward.unlockConditionIncentiveThreshold, 0)
        XCTAssertNil(reward.availableUntil())
        XCTAssertEqual(reward.iconName, "icon_background_beach")
        XCTAssertEqual(reward.actualClass, "warrior")
    }

    // MARK: APIShopCategory / APIShop

    func testShopCategoryAppliesEventAndHairKeys() throws {
        let json = """
        {"identifier":"hair","text":"Hair","purchaseAll":true,"pinType":"p",
         "event":{"start":"2026-01-01T00:00:00Z","end":"2026-02-01T00:00:00Z"},
         "items":[{"key":"1","path":"hair.bangs.1","end":"2026-03-01T00:00:00Z"},{"key":"x","path":"skin.x"}]}
        """
        let category = try decode(APIShopCategory.self, json)
        XCTAssertEqual(category.identifier, "hair")
        XCTAssertTrue(category.purchaseAll)
        XCTAssertEqual(category.items.count, 2)
        XCTAssertEqual(category.items[0].key, "hair.bangs.1")
        XCTAssertEqual(category.items[1].key, "x")
        XCTAssertNotNil(category.items[1].eventStart)
        XCTAssertNotNil(category.items[1].eventEnd)
        XCTAssertEqual(category.endDate, category.items[0].endDate, "takes end date from first item when category has none")
    }

    func testShopCategoryOwnEndDateWins() throws {
        let category = try decode(APIShopCategory.self, #"{"end":"2026-05-01T00:00:00Z","items":[{"end":"2026-03-01T00:00:00Z"}]}"#)
        XCTAssertEqual(category.endDate, ISO8601DateFormatter().date(from: "2026-05-01T00:00:00Z"))
    }

    func testNonMarketShopIsUnchanged() throws {
        let shop = try decode(APIShop.self, #"{"identifier":"questShop","text":"Quests","categories":[{"identifier":"pet","items":[{"key":"a"}]}]}"#)
        XCTAssertEqual(shop.text, "Quests")
        XCTAssertEqual(shop.categories.count, 1)
        XCTAssertEqual(shop.categories[0].items.count, 1)
    }

    func testMarketAddsSpecialCategoryWithGemAndFortify() throws {
        let shop = try decode(APIShop.self, #"{"identifier":"market","categories":[{"identifier":"eggs"}]}"#)
        XCTAssertEqual(shop.categories.map { $0.identifier }, ["eggs", "special"])
        let special = shop.categories[1]
        XCTAssertEqual(special.text, "Special")
        XCTAssertEqual(special.items.map { $0.key }, ["gem", "fortify"])
        XCTAssertEqual(special.items[0].currency, "gold")
        XCTAssertEqual(special.items[0].value, 20)
        XCTAssertEqual(special.items[1].currency, "gems")
    }

    func testMarketReusesExistingSpecialCategoryAndKeepsFortify() throws {
        let json = #"{"identifier":"market","categories":[{"identifier":"special","text":"Specials","items":[{"key":"fortify"}]},{"identifier":"food"}]}"#
        let shop = try decode(APIShop.self, json)
        XCTAssertEqual(shop.categories.map { $0.identifier }, ["food", "special"], "special is moved to the end")
        XCTAssertEqual(shop.categories[1].text, "Specials")
        XCTAssertEqual(shop.categories[1].items.map { $0.key }, ["fortify", "gem"], "no second fortify added")
    }

    func testShopWithMissingCategories() throws {
        XCTAssertTrue(try decode(APIShop.self, "{}").categories.isEmpty)
    }

    // MARK: APIAchievementList

    func testAchievementListFlattensCategories() throws {
        let json = """
        {"basic":{"achievements":{"streak":{"title":"Streak","earned":true,"optionalCount":4}}},
         "seasonal":{"achievements":{"snowball":{"title":"Snow"}}},
         "special":{"achievements":{"kickstarter":{"title":"KS"}}},
         "onboarding":{"achievements":{"createdTask":{"title":"Task"}}}}
        """
        let list = try decode(APIAchievementList.self, json)
        let byKey = Dictionary(uniqueKeysWithValues: list.achievements.map { ($0.key ?? "", $0) })
        XCTAssertEqual(byKey.count, 4)
        XCTAssertEqual(byKey["streak"]?.category, "basic")
        XCTAssertEqual(byKey["streak"]?.earned, true)
        XCTAssertEqual(byKey["streak"]?.optionalCount, 4)
        XCTAssertEqual(byKey["snowball"]?.category, "seasonal")
        XCTAssertEqual(byKey["kickstarter"]?.category, "special")
        XCTAssertEqual(byKey["createdTask"]?.category, "onboarding")
        XCTAssertEqual(byKey["snowball"]?.optionalCount, -1)
    }

    func testAchievementListIgnoresMissingCategories() throws {
        XCTAssertTrue(try decode(APIAchievementList.self, #"{"basic":"nope"}"#).achievements.isEmpty)
    }
}
