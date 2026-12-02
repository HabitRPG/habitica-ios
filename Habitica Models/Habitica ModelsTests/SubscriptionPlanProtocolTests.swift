//
//  SubscriptionPlanProtocolTests.swift
//  Habitica ModelsTests
//

import XCTest
@testable import Habitica_Models

private class TestConsecutive: SubscriptionConsecutiveProtocol {
    var hourglasses = 0
    var gemCapExtra = 0
    var count = 0
    var offset = 0
}

class SubscriptionPlanProtocolTests: XCTestCase {

    private var plan: PreviewSubscriptionPlan!

    override func setUp() {
        super.setUp()
        plan = PreviewSubscriptionPlan()
    }

    // MARK: isActive

    func testIsActiveWithoutCustomerIdIsFalse() {
        XCTAssertFalse(plan.isActive)
    }

    func testIsActiveWithCustomerIdAndNoTerminationIsTrue() {
        plan.customerId = "abc"
        XCTAssertTrue(plan.isActive)
    }

    func testIsActiveWithEmptyCustomerIdIsTrue() {
        plan.customerId = ""
        XCTAssertTrue(plan.isActive)
    }

    func testIsActiveTerminatedInPastIsFalse() {
        plan.customerId = "abc"
        plan.dateTerminated = Date(timeIntervalSinceNow: -60)
        XCTAssertFalse(plan.isActive)
    }

    func testIsActiveTerminatedJustNowIsFalse() {
        plan.customerId = "abc"
        plan.dateTerminated = Date()
        XCTAssertFalse(plan.isActive)
    }

    func testIsActiveTerminatedInFutureIsTrue() {
        plan.customerId = "abc"
        plan.dateTerminated = Date(timeIntervalSinceNow: 3600)
        XCTAssertTrue(plan.isActive)
    }

    func testIsActiveTerminatedInFutureWithoutCustomerIdIsFalse() {
        plan.dateTerminated = Date(timeIntervalSinceNow: 3600)
        XCTAssertFalse(plan.isActive)
    }

    func testIsActiveForGiftedAndGroupPlan() {
        plan.customerId = "Gift"
        XCTAssertTrue(plan.isActive)
        plan.customerId = "group-plan"
        XCTAssertTrue(plan.isActive)
    }

    // MARK: isGifted / isGroupPlanSub

    func testIsGifted() {
        XCTAssertFalse(plan.isGifted)
        plan.customerId = "Gift"
        XCTAssertTrue(plan.isGifted)
        XCTAssertFalse(plan.isGroupPlanSub)
        plan.customerId = "gift"
        XCTAssertFalse(plan.isGifted, "match is case sensitive")
        plan.customerId = "Gift "
        XCTAssertFalse(plan.isGifted)
    }

    func testIsGroupPlanSub() {
        XCTAssertFalse(plan.isGroupPlanSub)
        plan.customerId = "group-plan"
        XCTAssertTrue(plan.isGroupPlanSub)
        XCTAssertFalse(plan.isGifted)
        plan.customerId = "Group"
        XCTAssertFalse(plan.isGroupPlanSub)
        plan.customerId = "group_plan"
        XCTAssertFalse(plan.isGroupPlanSub)
    }

    // MARK: gems

    func testGemCapTotalWithoutConsecutiveIsBase() {
        XCTAssertEqual(plan.gemCapTotal, 24)
        XCTAssertEqual(plan.gemsRemaining, 24)
    }

    func testGemCapTotalAddsExtra() {
        let consecutive = TestConsecutive()
        consecutive.gemCapExtra = 26
        plan.consecutive = consecutive
        XCTAssertEqual(plan.gemCapTotal, 50)
        consecutive.gemCapExtra = 0
        XCTAssertEqual(plan.gemCapTotal, 24)
    }

    func testGemsRemaining() {
        let consecutive = TestConsecutive()
        consecutive.gemCapExtra = 2
        plan.consecutive = consecutive
        plan.gemsBought = 10
        XCTAssertEqual(plan.gemsRemaining, 16)
        plan.gemsBought = 26
        XCTAssertEqual(plan.gemsRemaining, 0)
    }

    func testGemsRemainingCanGoNegativeWhenOverCap() {
        plan.gemsBought = 30
        XCTAssertEqual(plan.gemsRemaining, -6)
    }

    // MARK: interval

    func testIntervalForKnownPlans() {
        let expected: [String: Int] = [
            "basic_earned": 1,
            "group_monthly": 1,
            "basic_3mo": 3,
            "basic_6mo": 6,
            "google_6mo": 6,
            "basic_12mo": 12
        ]
        for (planId, months) in expected {
            plan.planId = planId
            XCTAssertEqual(plan.interval, months, planId)
        }
    }

    func testIntervalForUnknownOrNilPlanIsZero() {
        XCTAssertEqual(plan.interval, 0)
        for planId in ["", "basic", "group_plan_auto", "BASIC_3MO"] {
            plan.planId = planId
            XCTAssertEqual(plan.interval, 0, planId)
        }
    }

    // MARK: hourglass

    func testMonthsUntilNextHourglassIsAlwaysOne() {
        XCTAssertEqual(plan.monthsUntilNextHourglass, 1)
        plan.planId = "basic_12mo"
        plan.extraMonths = 5
        plan.perkMonthCount = 2
        XCTAssertEqual(plan.monthsUntilNextHourglass, 1)
    }

    func testIsEligableForHourglassPromo() {
        XCTAssertTrue(plan.isEligableForHourglassPromo)
        plan.hourglassPromoReceived = Date()
        XCTAssertFalse(plan.isEligableForHourglassPromo)
    }

    // MARK: nextEstimatedPayment

    func testNextEstimatedPaymentForUnknownPlanInThePastIsNil() {
        for planId in [nil, "basic", "group_plan_auto"] as [String?] {
            plan.planId = planId
            plan.dateCurrentTypeCreated = Date(timeIntervalSinceNow: -86400 * 40)
            XCTAssertNil(plan.nextEstimatedPayment, planId ?? "nil")
        }
    }

    func testNextEstimatedPaymentWithoutDatesIsNil() {
        plan.planId = "basic_earned"
        XCTAssertNil(plan.nextEstimatedPayment)
    }

    func testNextEstimatedPaymentFutureStartIsReturnedUnchanged() {
        let future = Date(timeIntervalSinceNow: 86400)
        plan.planId = "basic_3mo"
        plan.dateCreated = future
        XCTAssertEqual(plan.nextEstimatedPayment, future)
    }

    func testNextEstimatedPaymentPrefersCurrentTypeCreated() {
        let created = Date(timeIntervalSinceNow: 86400 * 10)
        let typeCreated = Date(timeIntervalSinceNow: 86400 * 2)
        plan.planId = "basic_earned"
        plan.dateCreated = created
        plan.dateCurrentTypeCreated = typeCreated
        XCTAssertEqual(plan.nextEstimatedPayment, typeCreated)
    }

    func testNextEstimatedPaymentFallsBackToDateCreated() throws {
        let calendar = Calendar.current
        let created = try XCTUnwrap(calendar.date(byAdding: .day, value: -10, to: Date()))
        plan.planId = "basic_earned"
        plan.dateCreated = created
        XCTAssertEqual(plan.nextEstimatedPayment, calendar.date(byAdding: .month, value: 1, to: created))
    }

    func testNextEstimatedPaymentAdvancesByIntervalUntilFuture() throws {
        let calendar = Calendar.current
        let now = Date()
        for (planId, months) in [("basic_earned", 1), ("basic_3mo", 3), ("basic_6mo", 6), ("basic_12mo", 12)] {
            // started 2 years and 1 day ago
            let twoYearsAgo = try XCTUnwrap(calendar.date(byAdding: .year, value: -2, to: now))
            let start = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: twoYearsAgo))
            plan.planId = planId
            plan.dateCurrentTypeCreated = start
            guard let next = plan.nextEstimatedPayment else {
                XCTFail("expected a date for \(planId)")
                continue
            }
            XCTAssertGreaterThanOrEqual(next, now, planId)
            let previous = try XCTUnwrap(calendar.date(byAdding: .month, value: -months, to: next))
            XCTAssertLessThan(previous, now, "\(planId) should return the first payment after now")
            let elapsed = calendar.dateComponents([.month], from: start, to: next).month
            XCTAssertEqual((elapsed ?? -1) % months, 0, planId)
        }
    }

    // MARK: PreviewSubscriptionPlan defaults

    func testPreviewDefaults() {
        XCTAssertEqual(plan.quantity, 0)
        XCTAssertEqual(plan.gemsBought, 0)
        XCTAssertEqual(plan.perkMonthCount, 0)
        XCTAssertEqual(plan.cumulativeCount, 0)
        XCTAssertEqual(plan.extraMonths, 0)
        XCTAssertTrue(plan.mysteryItems.isEmpty)
        XCTAssertTrue(plan.isValid)
        XCTAssertNil(plan.planId)
        XCTAssertNil(plan.customerId)
        XCTAssertNil(plan.paymentMethod)
        XCTAssertNil(plan.consecutive)
        XCTAssertNil(plan.dateTerminated)
        XCTAssertNil(plan.dateUpdated)
        XCTAssertNil(plan.dateCreated)
        XCTAssertNil(plan.dateCurrentTypeCreated)
        XCTAssertNil(plan.hourglassPromoReceived)
    }
}
