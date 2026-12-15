//
//  BuySheetViewModelTests.swift
//  HabiticaTests
//

import XCTest
import Habitica_Models
import Habitica_API_Client
@testable import Habitica

class BuySheetViewModelTests: RepositoryTestCase {

    private var viewModel: BuySheetViewModel?

    override func tearDown() {
        viewModel = nil
        drain(0.1)
        super.tearDown()
    }

    private func reward(_ json: String) throws -> InAppRewardProtocol {
        return try JSONDecoder().decode(APIInAppReward.self, from: Data(json.utf8))
    }

    /// balance is in dollars: 4 gems each.
    private func user(gold: Float = 0, balance: Float = 0, hourglasses: Int = 0, gemsBought: Int = 0) throws -> UserProtocol {
        let json = """
        {"balance":\(balance),"stats":{"gp":\(gold)},
         "purchased":{"plan":{"customerId":"c","gemsBought":\(gemsBought),"consecutive":{"trinkets":\(hourglasses),"gemCapExtra":0,"count":0,"offset":0}}}}
        """
        return try JSONDecoder().decode(APIUser.self, from: Data(json.utf8))
    }

    private func makeViewModel(_ json: String, shop: String? = "market", user: UserProtocol? = nil) throws -> BuySheetViewModel {
        let viewModel = BuySheetViewModel(item: try reward(json), shopIdentifier: shop, onInventoryRefresh: nil)
        drain(0.05)
        viewModel.user = user
        self.viewModel = viewModel
        return viewModel
    }

    func testCurrencyDefaultsToGold() throws {
        XCTAssertEqual(try makeViewModel(#"{"key":"a"}"#).itemCurrency, .gold)
        XCTAssertEqual(try makeViewModel(#"{"key":"a","currency":"bogus"}"#).itemCurrency, .gold)
        XCTAssertEqual(try makeViewModel(#"{"key":"a","currency":"gems"}"#).itemCurrency, .gem)
        XCTAssertEqual(try makeViewModel(#"{"key":"a","currency":"hourglasses"}"#).itemCurrency, .hourglass)
    }

    func testOwnedAmountMatchesCurrency() throws {
        let user = try self.user(gold: 12.9, balance: 2, hourglasses: 3)
        XCTAssertEqual(try makeViewModel(#"{"key":"a"}"#, user: user).userCurrencyOwned, 12)
        XCTAssertEqual(try makeViewModel(#"{"key":"a","currency":"gems"}"#, user: user).userCurrencyOwned, 8)
        XCTAssertEqual(try makeViewModel(#"{"key":"a","currency":"hourglasses"}"#, user: user).userCurrencyOwned, 3)
        XCTAssertEqual(try makeViewModel(#"{"key":"a"}"#).userCurrencyOwned, 0)
    }

    func testTotalValueScalesWithQuantity() throws {
        let viewModel = try makeViewModel(#"{"key":"a","value":2.5}"#)
        XCTAssertEqual(viewModel.totalValue, 2.5)
        viewModel.quantity = 4
        XCTAssertEqual(viewModel.totalValue, 10)
    }

    func testGoldAffordability() throws {
        let viewModel = try makeViewModel(#"{"key":"a","value":10}"#, user: try user(gold: 25))
        viewModel.quantity = 2
        XCTAssertTrue(viewModel.canAfford)
        XCTAssertTrue(viewModel.canAffordDisplay)
        XCTAssertTrue(viewModel.canBuy)
        viewModel.quantity = 3
        XCTAssertFalse(viewModel.canAfford)
        XCTAssertFalse(viewModel.canAffordDisplay)
        XCTAssertFalse(viewModel.canBuy)
        XCTAssertFalse(viewModel.canBuyDisplay)
    }

    func testGemAndHourglassItemsAlwaysLookAffordable() throws {
        // the sheet stays tappable so buying can lead to the "get more" flow
        for currency in ["gems", "hourglasses"] {
            let viewModel = try makeViewModel(#"{"key":"a","value":50,"currency":"\#(currency)"}"#, user: try user())
            XCTAssertFalse(viewModel.canAfford, currency)
            XCTAssertTrue(viewModel.canAffordDisplay, currency)
            XCTAssertTrue(viewModel.canBuyDisplay, currency)
            XCTAssertFalse(viewModel.canBuy, currency)
        }
    }

    func testLockedItemCannotBeBought() throws {
        let viewModel = try makeViewModel(#"{"key":"a","value":1,"locked":true}"#, user: try user(gold: 100))
        XCTAssertTrue(viewModel.isLocked)
        XCTAssertTrue(viewModel.canAfford)
        XCTAssertFalse(viewModel.canBuy)
        XCTAssertFalse(viewModel.canBuyDisplay)
    }

    func testGemsForGoldBlockedAtGemCap() throws {
        let json = #"{"key":"gem","value":20,"purchaseType":"gems"}"#
        XCTAssertTrue(try makeViewModel(json, user: try user(gold: 100, gemsBought: 23)).canBuyDisplay)
        XCTAssertFalse(try makeViewModel(json, user: try user(gold: 100, gemsBought: 24)).canBuyDisplay)
    }

    func testItemFlags() throws {
        XCTAssertTrue(try makeViewModel(#"{"key":"potion"}"#).isInstantUse)
        XCTAssertTrue(try makeViewModel(#"{"key":"x","purchaseType":"fortify"}"#).isInstantUse)
        XCTAssertTrue(try makeViewModel(#"{"key":"x","purchaseType":"rebirth_orb"}"#).isInstantUse)
        XCTAssertFalse(try makeViewModel(#"{"key":"x","purchaseType":"eggs"}"#).isInstantUse)

        XCTAssertFalse(try makeViewModel(#"{"key":"armoire"}"#).canPin)
        XCTAssertFalse(try makeViewModel(#"{"key":"potion"}"#).canPin)
        XCTAssertTrue(try makeViewModel(#"{"key":"x"}"#).canPin)
    }

    func testBulkPurchase() throws {
        XCTAssertTrue(try makeViewModel(#"{"key":"gem"}"#).canBulkPurchase)
        for type in ["eggs", "hatchingPotions", "food"] {
            XCTAssertTrue(try makeViewModel(#"{"key":"x","purchaseType":"\#(type)"}"#).canBulkPurchase, type)
        }
        XCTAssertTrue(try makeViewModel(#"{"key":"x","pinType":"seasonalSpell"}"#).canBulkPurchase)
        XCTAssertFalse(try makeViewModel(#"{"key":"x","purchaseType":"gear"}"#).canBulkPurchase)
        XCTAssertFalse(try makeViewModel(#"{"key":"x"}"#).canBulkPurchase)
    }

    func testKeyboardNotificationsUpdateHeight() throws {
        let viewModel = try makeViewModel(#"{"key":"x"}"#)
        viewModel.keyboardHeight = 99
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        XCTAssertEqual(viewModel.keyboardHeight, 0)
    }

    // MARK: Promotion keys

    func testExtraGemsPromotionKeys() {
        let expected: [String: String] = [
            "spring_extra_gems": "spring_extra_gems", "springExtraGems": "spring_extra_gems",
            "summer_extra_gems": "summer_extra_gems", "summerExtraGems": "summer_extra_gems",
            "fall_extra_gems": "fall_extra_gems", "fall2020": "fall_extra_gems", "fallExtraGems": "fall_extra_gems",
            "winter_extra_gems": "winter_extra_gems", "winterExtraGems": "winter_extra_gems",
            "flash_extra_gems": "flash_extra_gems", "flashExtraGems": "flash_extra_gems",
            "spooky_extra_gems": "spooky_extra_gems", "fall2020SecondPromo": "spooky_extra_gems", "spookyExtraGems": "spooky_extra_gems"
        ]
        let start = Date(timeIntervalSince1970: 1_000_000)
        let end = Date(timeIntervalSince1970: 2_000_000)
        for (key, identifier) in expected {
            let promo = HabiticaPromotionType.getPromoFromKey(key: key, startDate: start, endDate: end)
            XCTAssertEqual(promo?.identifier, identifier, key)
            XCTAssertEqual(promo?.promoType, .gemsAmount, key)
            XCTAssertEqual(promo?.startDate, start, key)
            XCTAssertEqual(promo?.endDate, end, key)
        }
    }

    func testExtraGemsPromotionDefaultDates() {
        let promo = ExtraGemsPromotion(identifier: "x", startDate: nil, endDate: nil)
        XCTAssertLessThan(promo.startDate, promo.endDate)
    }
}
