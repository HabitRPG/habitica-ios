//
//  GiftOneGetOnePromotionTests.swift
//  HabiticaTests
//

import XCTest
import UIKit
import ReactiveSwift
import Habitica_Models
@testable import Habitica

private final class TestEvent: WorldStateEventProtocol {
    var eventKey: String?
    var start: Date?
    var end: Date?
    var promo: String?
    var npcImageSuffix: String?
    var aprilFools: String?
    var gear: Bool = false
    var season: String?
    var spriteSubstitutions: [String: [String: String]]?

    init(eventKey: String? = nil, start: Date? = nil, end: Date? = nil, promo: String? = nil) {
        self.eventKey = eventKey
        self.start = start
        self.end = end
        self.promo = promo
    }
}

private final class TestWorldState: WorldStateProtocol {
    var worldBoss: QuestStateProtocol?
    var npcImageSuffix: String?
    var currentEvent: WorldStateEventProtocol?
    var events: [WorldStateEventProtocol]
    var isValid: Bool { true }
    var isManaged: Bool { false }

    init(events: [WorldStateEventProtocol]) {
        self.events = events
    }
}

class GiftOneGetOnePromotionTests: XCTestCase {

    private let utc = TimeZone(identifier: "UTC")!
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var originalTimeZone: TimeZone!

    override func setUp() {
        super.setUp()
        suiteName = "GiftOneGetOnePromotionTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        originalTimeZone = NSTimeZone.default
        NSTimeZone.default = utc
    }

    override func tearDown() {
        NSTimeZone.default = originalTimeZone
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func makeRepository(events: [WorldStateEventProtocol]) -> ConfigRepository {
        let repository = ConfigRepository(userConfig: defaults, notificationCenter: NotificationCenter()) { _ in .never }
        repository.worldState = TestWorldState(events: events)
        return repository
    }

    private func gradients(_ layer: CALayer) -> [CAGradientLayer] {
        return layer.sublayers?.compactMap { $0 as? CAGradientLayer } ?? []
    }

    // MARK: - Dates

    func testUsesGivenDates() {
        let start = date(2026, 12, 1, hour: 17)
        let end = date(2027, 1, 6, hour: 23)
        let promo = GiftOneGetOnePromotion(startDate: start, endDate: end)
        XCTAssertEqual(promo.startDate, start)
        XCTAssertEqual(promo.endDate, end)
    }

    func testMissingDatesFallBackToUTCMidnightDefaults() {
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: nil)
        XCTAssertEqual(promo.startDate, date(2020, 12, 17))
        XCTAssertEqual(promo.endDate, date(2021, 1, 7))
    }

    func testOnlyMissingStartDateFallsBack() {
        let end = date(2027, 1, 1)
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: end)
        XCTAssertEqual(promo.startDate, date(2020, 12, 17))
        XCTAssertEqual(promo.endDate, end)
    }

    // MARK: - Static values

    func testExposedValues() {
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: nil)
        XCTAssertEqual(promo.identifier, "g1g1")
        XCTAssertEqual(promo.promoType, .subscription)
        XCTAssertFalse(promo.isWebPromo)
        XCTAssertEqual(promo.pinnedPillTitle, L10n.giftOneGetOneTitle)
        XCTAssertNil(promo.pinnedPillTitleImage)
        XCTAssertNotNil(promo.pinnedPillLeftArt)
        XCTAssertNil(promo.pinnedPillBackground)
        XCTAssertEqual(promo.pinnedPillArrowColor, .white)
        XCTAssertEqual(promo.pinnedPillArtHeight, 40)
        XCTAssertEqual(promo.pinnedPillArtInset, 6)
        XCTAssertEqual(promo.pinnedPillTitleSpacing, 13)
        XCTAssertTrue(promo.hasPinnedPill)
        XCTAssertEqual(promo.backgroundColor, UIColor("#925CF3"))
        XCTAssertEqual(promo.gradientStart, UIColor("#3BCAD7"))
        XCTAssertEqual(promo.gradientEnd, UIColor("#925CF3"))
        XCTAssertEqual(promo.buttonBackground, ThemeService.shared.theme.contentBackgroundColor)
    }

    // MARK: - Selection by key

    func testPromoKeysMapToGiftOneGetOne() {
        for key in ["g1g1", "g1g1Sale"] {
            let promo = HabiticaPromotionType.getPromoFromKey(key: key, startDate: date(2026, 12, 1), endDate: date(2027, 1, 1))
            XCTAssertTrue(promo is GiftOneGetOnePromotion, key)
            XCTAssertEqual(promo?.startDate, date(2026, 12, 1))
            XCTAssertEqual(promo?.endDate, date(2027, 1, 1))
        }
    }

    func testPromoKeyIsCaseSensitive() {
        XCTAssertNil(HabiticaPromotionType.getPromoFromKey(key: "G1G1", startDate: nil, endDate: nil))
        XCTAssertNil(HabiticaPromotionType.getPromoFromKey(key: "", startDate: nil, endDate: nil))
    }

    func testEnumCaseResolvesToPromotion() {
        let promo = HabiticaPromotionType.getPromoFromKey(key: HabiticaPromotions.g1g1Sale.rawValue, startDate: nil, endDate: nil)
        XCTAssertTrue(promo is GiftOneGetOnePromotion)
        XCTAssertEqual(HabiticaPromotions.g1g1Sale.niceName, "Gift One Get One Sale")
        XCTAssertTrue(HabiticaPromotions.all.contains(.g1g1Sale))
    }

    // MARK: - Selection from world state

    func testActiveEventIsSelected() {
        let start = Date().addingTimeInterval(-86400)
        let end = Date().addingTimeInterval(86400)
        let repository = makeRepository(events: [TestEvent(eventKey: "winter", start: start, end: end, promo: "g1g1")])
        let promo = repository.activePromotion()
        XCTAssertTrue(promo is GiftOneGetOnePromotion)
        XCTAssertEqual(promo?.startDate, start)
        XCTAssertEqual(promo?.endDate, end)
    }

    func testEventKeyUsedWhenPromoMissing() {
        let repository = makeRepository(events: [TestEvent(eventKey: "g1g1Sale", end: Date().addingTimeInterval(3600))])
        XCTAssertTrue(repository.activePromotion() is GiftOneGetOnePromotion)
    }

    func testPromoTakesPrecedenceOverEventKey() {
        let repository = makeRepository(events: [TestEvent(eventKey: "g1g1", end: Date().addingTimeInterval(3600), promo: "spring_extra_gems")])
        XCTAssertTrue(repository.activePromotion() is SpringExtraGemsPromotion)
    }

    func testEventWithoutKeysIsIgnored() {
        let repository = makeRepository(events: [TestEvent(end: Date().addingTimeInterval(3600))])
        XCTAssertNil(repository.activePromotion())
    }

    func testNoWorldStateMeansNoPromotion() {
        let repository = ConfigRepository(userConfig: defaults, notificationCenter: NotificationCenter()) { _ in .never }
        XCTAssertNil(repository.activePromotion())
    }

    func testExpiredEventIsNotSelected() {
        let repository = makeRepository(events: [TestEvent(start: Date().addingTimeInterval(-86400 * 10),
                                                           end: Date().addingTimeInterval(-1), promo: "g1g1")])
        XCTAssertNil(repository.activePromotion())
    }

    func testEndBoundary() {
        let justActive = makeRepository(events: [TestEvent(end: Date().addingTimeInterval(5), promo: "g1g1")])
        XCTAssertNotNil(justActive.activePromotion())
        let justEnded = makeRepository(events: [TestEvent(end: Date().addingTimeInterval(-0.001), promo: "g1g1")])
        XCTAssertNil(justEnded.activePromotion())
    }

    func testMissingEndDateFallsBackToExpiredDefault() {
        let repository = makeRepository(events: [TestEvent(start: Date(), end: nil, promo: "g1g1")])
        XCTAssertNil(repository.activePromotion())
    }

    /// Characterization: the start date is not checked, a promo that has not started yet is still returned.
    func testNotYetStartedEventIsStillSelected() {
        let start = Date().addingTimeInterval(86400)
        let repository = makeRepository(events: [TestEvent(start: start, end: start.addingTimeInterval(86400), promo: "g1g1")])
        XCTAssertEqual(repository.activePromotion()?.startDate, start)
    }

    func testUnknownEventsDoNotHideGiftOneGetOne() {
        let repository = makeRepository(events: [
            TestEvent(eventKey: "g1g1", end: Date().addingTimeInterval(3600)),
            TestEvent(eventKey: "unknown_event", end: Date().addingTimeInterval(3600))
        ])
        XCTAssertTrue(repository.activePromotion() is GiftOneGetOnePromotion)
    }

    func testOverlappingPromotionsLastOneWins() {
        let end = Date().addingTimeInterval(3600)
        let repository = makeRepository(events: [
            TestEvent(end: end, promo: "spring_extra_gems"),
            TestEvent(end: end, promo: "g1g1")
        ])
        XCTAssertTrue(repository.activePromotion() is GiftOneGetOnePromotion)
    }

    func testExpiredLaterEventHidesActiveGiftOneGetOne() {
        let repository = makeRepository(events: [
            TestEvent(end: Date().addingTimeInterval(3600), promo: "g1g1"),
            TestEvent(end: Date().addingTimeInterval(-3600), promo: "spring_extra_gems")
        ])
        XCTAssertTrue(repository.activePromotion() is GiftOneGetOnePromotion)
    }

    func testDebugOverrideUsesWindowAroundToday() {
        defaults.set("g1g1", forKey: "activePromo")
        // override wins over world state events
        let repository = makeRepository(events: [TestEvent(end: Date().addingTimeInterval(3600), promo: "spring_extra_gems")])
        let promo = repository.activePromotion()
        let today = Calendar.current.startOfDay(for: Date())
        XCTAssertTrue(promo is GiftOneGetOnePromotion)
        XCTAssertEqual(promo?.startDate, Calendar.current.date(byAdding: .day, value: -3, to: today))
        XCTAssertEqual(promo?.endDate, Calendar.current.date(byAdding: .day, value: 4, to: today))
    }

    // MARK: - View configuration

    func testConfigurePillReplacesGradient() {
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: nil)
        let pill = PillView(frame: CGRect(x: 0, y: 0, width: 120, height: 30))
        pill.backgroundColor = .red
        promo.configurePill(pill)
        promo.configurePill(pill)
        XCTAssertNil(pill.backgroundColor)
        XCTAssertEqual(pill.textColor, .white)
        let layers = gradients(pill.layer)
        XCTAssertEqual(layers.count, 1)
        XCTAssertTrue(pill.layer.sublayers?.first === layers.first)
        XCTAssertEqual(layers.first?.cornerRadius, 15)
        XCTAssertEqual(layers.first?.frame, CGRect(x: 0, y: 0, width: 120, height: 30))
        XCTAssertEqual(layers.first?.colors?.count, 2)
        XCTAssertEqual(layers.first?.startPoint, CGPoint(x: 0, y: 0))
        XCTAssertEqual(layers.first?.endPoint, CGPoint(x: 1, y: 1))
    }

    func testConfigurePromoMenuView() {
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: nil)
        let view = PromoMenuView(frame: CGRect(x: 0, y: 0, width: 320, height: 160))
        promo.configurePromoMenuView(view: view)
        XCTAssertEqual(view.titleView.text, L10n.giftOneGetOneTitle)
        XCTAssertEqual(view.descriptionView.text, L10n.giftOneGetOneDescription)
        XCTAssertEqual(view.descriptionView.numberOfLines, 2)
        XCTAssertEqual(view.actionButton.attributedTitle(for: .normal)?.string, L10n.viewOffer)
        XCTAssertTrue(view.durationView.isHidden)
        XCTAssertEqual(view.cardTopPadding, 13)
        XCTAssertEqual(view.textGap, 1)
        XCTAssertEqual(view.buttonGap, 8)
        XCTAssertNotNil(view.leftImageView.image)
        XCTAssertNotNil(view.rightImageView.image)
    }

    func testConfigurePurchaseBannerShowsEndDate() throws {
        try requireEnglish()
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: date(2027, 1, 7))
        let view = PromoBannerView(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        promo.configurePurchaseBanner(view: view)
        promo.configurePurchaseBanner(view: view)
        XCTAssertEqual(view.titleView.text, L10n.GiftOneGetOneData.purchaseBannerTitle("Jan 7"))
        XCTAssertEqual(view.titleView.textColor, .white)
        XCTAssertNil(view.backgroundColor)
        XCTAssertEqual(gradients(view.layer).count, 1)
        XCTAssertNotNil(view.leftImageView.image)
        XCTAssertNotNil(view.rightImageView.image)
    }

    func testPurchaseBannerUsesLocalTimeZone() throws {
        try requireEnglish()
        NSTimeZone.default = TimeZone(identifier: "America/New_York")!
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: date(2027, 1, 7))
        let view = PromoBannerView(frame: .zero)
        promo.configurePurchaseBanner(view: view)
        // 00:00 UTC is still the previous evening in New York
        XCTAssertEqual(view.titleView.text, L10n.GiftOneGetOneData.purchaseBannerTitle("Jan 6"))
    }

    func testGemViewIsLeftUntouched() {
        let promo = GiftOneGetOnePromotion(startDate: nil, endDate: nil)
        let cell = GemPurchaseCell(frame: .zero)
        let before = cell.backgroundColor
        promo.configureGemView(view: cell, regularAmount: 21)
        XCTAssertEqual(cell.backgroundColor, before)
    }

    /// Expected strings use English month names; the test plan also runs other languages
    private func requireEnglish() throws {
        try XCTSkipUnless(Locale.current.languageCode == "en", "date strings are English only")
    }

    private func makeInfoViewController() -> PromotionInfoViewController {
        let controller = StoryboardScene.Main.promotionInfoViewController.instantiate()
        controller.loadViewIfNeeded()
        return controller
    }

    func testConfigureInfoView() throws {
        try requireEnglish()
        let promo = GiftOneGetOnePromotion(startDate: date(2026, 12, 17), endDate: date(2027, 1, 7))
        let controller = makeInfoViewController()
        promo.configureInfoView(controller)
        promo.configureInfoView(controller)
        let banner = controller.promoBanner!
        XCTAssertEqual(banner.titleView.text, L10n.giftOneGetOneTitle)
        XCTAssertEqual(banner.descriptionLabel.text, L10n.limitedEvent.uppercased())
        XCTAssertEqual(banner.durationLabel.text, L10n.xToY("Dec 17", "Jan 7"))
        XCTAssertEqual(banner.titleTopMargin, 19)
        XCTAssertEqual(banner.descriptionTopMargin, 4)
        XCTAssertEqual(banner.durationTopMargin, 10)
        XCTAssertEqual(gradients(banner.layer).count, 1)
        XCTAssertEqual(gradients(controller.promptButton.layer).count, 1)
        XCTAssertEqual(controller.promptText, L10n.GiftOneGetOneData.infoPrompt)
        XCTAssertEqual(controller.promptButton.title(for: .normal), L10n.giftSubscription)
        XCTAssertEqual(controller.instructionsDescription, L10n.GiftOneGetOneData.infoInstructions)
        XCTAssertEqual(controller.textLineSpacing, 2)
        XCTAssertEqual(controller.promptHorizontalInset, 10)
        XCTAssertEqual(controller.descriptionHorizontalInset, 5)
        XCTAssertEqual(controller.mainStackView.layoutMargins, UIEdgeInsets(top: 32, left: 16, bottom: 16, right: 16))
    }

    func testInfoLimitationsShowOrdinalLocalDateAndUTCTime() throws {
        try requireEnglish()
        let promo = GiftOneGetOnePromotion(startDate: date(2026, 12, 17), endDate: date(2027, 1, 2, hour: 23))
        let controller = makeInfoViewController()
        promo.configureInfoView(controller)
        let text = controller.limitationsDescription ?? ""
        XCTAssertTrue(text.contains("December 17th"), text)
        XCTAssertTrue(text.contains("(00:00 UTC)"), text)
        XCTAssertTrue(text.contains("January 2nd"), text)
        XCTAssertTrue(text.contains("(23:00 UTC)"), text)
    }

    func testInfoLimitationsInOtherTimeZones() throws {
        try requireEnglish()
        NSTimeZone.default = TimeZone(identifier: "Asia/Tokyo")!
        // 23:00 UTC on Jan 2 is Jan 3 in Tokyo, UTC part keeps the UTC time
        let promo = GiftOneGetOnePromotion(startDate: date(2026, 12, 20, hour: 12), endDate: date(2027, 1, 2, hour: 23))
        let controller = makeInfoViewController()
        promo.configureInfoView(controller)
        let text = controller.limitationsDescription ?? ""
        XCTAssertTrue(text.contains("December 20th"), text)
        XCTAssertTrue(text.contains("(12:00 UTC)"), text)
        XCTAssertTrue(text.contains("January 3rd"), text)
        XCTAssertTrue(text.contains("(23:00 UTC)"), text)
        XCTAssertEqual(controller.promoBanner.durationLabel.text, L10n.xToY("Dec 20", "Jan 3"))
    }
}
