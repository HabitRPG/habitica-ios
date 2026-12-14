//
//  PurchaseHandlerTests.swift
//  HabiticaTests
//
//  StoreKit is replaced by FakePurchaseStore, the Habitica server by StubURLProtocol.
//

import XCTest
import StoreKit
import SwiftyStoreKit
import Habitica_Models
import Habitica_API_Client
@testable import Habitica

final class FakePurchaseStore: PurchaseStore {
    /// nil means the purchase sheet never answers.
    var purchaseResult: ((String) -> PurchaseResult)?
    var receiptResult: FetchReceiptResult = .success(receiptData: Data("receipt".utf8))
    var entitlements: [String] = []

    private(set) var purchases: [(productId: String, username: String)] = []
    private(set) var receiptFetches = 0
    private(set) var finished: [String?] = []

    func purchaseProduct(_ productId: String, applicationUsername: String, completion: @escaping (PurchaseResult) -> Void) {
        purchases.append((productId, applicationUsername))
        if let result = purchaseResult?(productId) {
            completion(result)
        }
    }

    func fetchReceipt(completion: @escaping (FetchReceiptResult) -> Void) {
        receiptFetches += 1
        completion(receiptResult)
    }

    func finishTransaction(_ transaction: PaymentTransaction) {
        finished.append(transaction.transactionIdentifier)
    }

    func currentEntitlementProductIDs() async -> [String] {
        return entitlements
    }
}

final class FakeTransaction: SKPaymentTransaction {
    private let fakePayment: SKPayment
    private let fakeState: SKPaymentTransactionState
    private let fakeIdentifier: String?
    private let fakeOriginal: SKPaymentTransaction?

    init(_ productID: String, state: SKPaymentTransactionState = .purchased, id: String? = "txn-1", original: SKPaymentTransaction? = nil) {
        let payment = SKMutablePayment()
        payment.productIdentifier = productID
        fakePayment = payment
        fakeState = state
        fakeIdentifier = id
        fakeOriginal = original
        super.init()
    }

    override var payment: SKPayment { fakePayment }
    override var transactionState: SKPaymentTransactionState { fakeState }
    override var transactionIdentifier: String? { fakeIdentifier }
    override var original: SKPaymentTransaction? { fakeOriginal }
    override var transactionDate: Date? { nil }
}

/// Debug builds never allow purchases; this lets the purchase flows run.
private final class AllowedPurchaseHandler: PurchaseHandler {
    override func isAllowedToMakePurchases() -> Bool { true }
}

class PurchaseHandlerTests: RepositoryTestCase {

    private let gems = "com.habitrpg.ios.Habitica.21gems"
    private let monthly = "subscription1month"
    private let threeMonths = "com.habitrpg.ios.habitica.subscription.3month"
    private let giftMonth = "com.habitrpg.ios.habitica.norenew_subscription.1month"
    private let recipient = "99999999-8888-7777-6666-555555555555"

    private var store: FakePurchaseStore!
    private var handler: PurchaseHandler!
    private let defaults = UserDefaults(suiteName: "PurchaseHandlerTests")!

    override func setUp() {
        super.setUp()
        UserRepository.lastSubscriptionCall = nil
        defaults.removePersistentDomain(forName: "PurchaseHandlerTests")
        store = FakePurchaseStore()
        handler = AllowedPurchaseHandler(store: store, defaults: defaults)
        stub("GET", "user", data: (try? userJSON()) ?? "{}")
    }

    override func tearDown() {
        UserRepository.lastSubscriptionCall = nil
        super.tearDown()
    }

    // MARK: Helpers

    private func details(_ productID: String, id: String? = "txn-1", needsFinish: Bool = true) -> PurchaseDetails {
        let transaction = FakeTransaction(productID, id: id)
        return PurchaseDetails(productId: productID, quantity: 1, product: SKProduct(), transaction: transaction,
                               originalTransaction: nil, needsFinishTransaction: needsFinish)
    }

    private func succeed(_ productID: String, id: String? = "txn-1", needsFinish: Bool = true) {
        store.purchaseResult = { [unowned self] _ in .success(purchase: self.details(productID, id: id, needsFinish: needsFinish)) }
    }

    private func stubVerifySuccess(delay: TimeInterval = 0) {
        stub("POST", "iap/ios/verify", delay: delay)
    }

    private func result(timeout: TimeInterval = 5, _ call: (@escaping (Bool) -> Void) -> Void) -> Bool? {
        let done = expectation(description: "completion")
        var result: Bool?
        call { status in
            result = status
            done.fulfill()
        }
        wait(for: [done], timeout: timeout)
        return result
    }

    /// A user whose subscription plan has the given fields, e.g. `"customerId":"Gift"`.
    private func user(plan: String = "") throws -> UserProtocol {
        let json = try userJSON().replacingOccurrences(of: "\"plan\":{", with: "\"plan\":{\(plan)\(plan.isEmpty ? "" : ",")")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(APIUser.self, from: Data(json.utf8))
    }

    private func subscribedUser(customerID: String = "orig-1", planID: String = "basic_earned") throws -> UserProtocol {
        let user = try user(plan: #""customerId":"\#(customerID)","planId":"\#(planID)","dateCreated":"2024-01-01T00:00:00Z","paymentMethod":"Apple""#)
        XCTAssertTrue(user.isSubscribed)
        XCTAssertNotNil(user.purchased?.subscriptionPlan?.dateCreated)
        return user
    }

    // MARK: Product classification

    func testProductClassification() {
        for id in PurchaseHandler.IAPIdentifiers {
            XCTAssertTrue(handler.isInAppPurchase(id))
            XCTAssertFalse(handler.isSubscription(id))
            XCTAssertFalse(handler.isNoRenewSubscription(id))
        }
        for id in PurchaseHandler.subscriptionIdentifiers {
            XCTAssertTrue(handler.isSubscription(id))
            XCTAssertFalse(handler.isInAppPurchase(id))
            XCTAssertFalse(handler.isNoRenewSubscription(id))
        }
        for id in PurchaseHandler.noRenewSubscriptionIdentifiers {
            XCTAssertTrue(handler.isNoRenewSubscription(id))
            XCTAssertFalse(handler.isSubscription(id))
            XCTAssertFalse(handler.isInAppPurchase(id))
        }
        for id in ["", "com.habitrpg.ios.Habitica.21GEMS", "unknown"] {
            XCTAssertFalse(handler.isInAppPurchase(id) || handler.isSubscription(id) || handler.isNoRenewSubscription(id), id)
        }
    }

    func testEverySubscriptionHasAHabiticaPlanBothWays() {
        for id in PurchaseHandler.subscriptionIdentifiers {
            let plan = try? XCTUnwrap(PurchaseHandler.habiticaSubMapping[id])
            XCTAssertEqual(PurchaseHandler.habiticaSubMappingReversed[plan ?? ""], id)
        }
        XCTAssertEqual(PurchaseHandler.habiticaSubMappingReversed.count, PurchaseHandler.subscriptionIdentifiers.count)
    }

    func testDebugBuildsNeverAllowPurchases() {
        XCTAssertFalse(PurchaseHandler(store: store, defaults: defaults).isAllowedToMakePurchases())
    }

    // MARK: Cancellation rule

    func testShouldCancel() {
        typealias Reason = Product.SubscriptionInfo.RenewalInfo.ExpirationReason
        XCTAssertFalse(PurchaseHandler.shouldCancel(willAutoRenew: true, expirationReason: nil, isInBillingRetry: false))
        XCTAssertTrue(PurchaseHandler.shouldCancel(willAutoRenew: false, expirationReason: nil, isInBillingRetry: false))
        XCTAssertTrue(PurchaseHandler.shouldCancel(willAutoRenew: true, expirationReason: .autoRenewDisabled, isInBillingRetry: false))
        XCTAssertTrue(PurchaseHandler.shouldCancel(willAutoRenew: true, expirationReason: .didNotConsentToPriceIncrease, isInBillingRetry: false))
        XCTAssertTrue(PurchaseHandler.shouldCancel(willAutoRenew: true, expirationReason: .productUnavailable, isInBillingRetry: true))
        // Billing problems only cancel once Apple stopped retrying
        XCTAssertFalse(PurchaseHandler.shouldCancel(willAutoRenew: true, expirationReason: .billingError, isInBillingRetry: true))
        XCTAssertTrue(PurchaseHandler.shouldCancel(willAutoRenew: true, expirationReason: .billingError, isInBillingRetry: false))
        XCTAssertTrue(PurchaseHandler.shouldCancel(willAutoRenew: false, expirationReason: .billingError, isInBillingRetry: true))
    }

    // MARK: Buying gems

    func testPurchaseGemsSendsReceiptAndFinishes() throws {
        succeed(gems)
        stubVerifySuccess()

        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, true)
        XCTAssertEqual(store.purchases.first?.productId, gems)
        XCTAssertEqual(store.purchases.first?.username, userID)
        XCTAssertEqual(store.finished, ["txn-1"])
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/verify") ?? -1)
        let transaction = try XCTUnwrap(body["transaction"] as? [String: Any])
        XCTAssertEqual(transaction["receipt"] as? String, Data("receipt".utf8).base64EncodedString())
        XCTAssertNil(body["gift"])
    }

    func testPurchaseGemsRefreshesUserAfterSuccess() {
        succeed(gems)
        stubVerifySuccess()
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, true)
        waitForRequests(2)
        XCTAssertTrue(requestedPaths.contains("GET user"), "\(requestedPaths)")
    }

    func testPurchaseGemsDoesNotFinishWhenNotNeeded() {
        succeed(gems, needsFinish: false)
        stubVerifySuccess()
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, true)
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testPurchaseGemsKeepsTransactionWhenServerFails() {
        succeed(gems)
        stub("POST", "iap/ios/verify", status: 500)
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, false)
        XCTAssertTrue(store.finished.isEmpty, "StoreKit must redeliver it")
    }

    func testAlreadyUsedReceiptInSuccessfulResponseCountsAsSuccess() {
        succeed(gems)
        stubRaw("POST", "iap/ios/verify", status: 200, body: #"{"success":false,"error":"RECEIPT_ALREADY_USED","data":{}}"#)
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, true)
        XCTAssertEqual(store.finished, ["txn-1"])
    }

    func testAlreadyUsedReceiptAsHTTPErrorCountsAsSuccess() {
        // How the server actually reports it: 401 NotAuthorized with the reason in `message`
        succeed(gems)
        stubRaw("POST", "iap/ios/verify", status: 401, body: #"{"success":false,"error":"NotAuthorized","message":"RECEIPT_ALREADY_USED"}"#)
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, true)
        XCTAssertEqual(store.finished, ["txn-1"])
    }

    func testOtherServerErrorIsAFailure() {
        succeed(gems)
        stubRaw("POST", "iap/ios/verify", status: 401, body: #"{"success":false,"error":"INVALID_RECEIPT","message":"nope"}"#)
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, false)
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testPurchaseGemsFailsWhenReceiptCannotBeRead() {
        succeed(gems)
        store.receiptResult = .error(error: .noReceiptData)
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, false)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testPurchaseGemsStoreErrorAndDeferredFail() {
        store.purchaseResult = { _ in .error(error: SKError(.paymentCancelled)) }
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, false)
        let gemsID = gems
        store.purchaseResult = { [unowned self] _ in .deferred(purchase: self.details(gemsID)) }
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, false)
        XCTAssertEqual(store.receiptFetches, 0)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testPurchaseGemsBlockedWhenNotAllowed() {
        let blocked = PurchaseHandler(store: store, defaults: defaults)
        XCTAssertEqual(result { blocked.purchaseGems(gems, completion: $0) }, false)
        XCTAssertTrue(store.purchases.isEmpty)
    }

    // MARK: Gifting gems

    func testGiftGemsSendsRecipientAndClearsPendingGift() throws {
        succeed(gems)
        stubVerifySuccess()
        XCTAssertEqual(result { handler.giftGems(gems, recipientID: recipient, completion: $0) }, true)
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/verify") ?? -1)
        XCTAssertEqual((body["gift"] as? [String: Any])?["uuid"] as? String, recipient)
        XCTAssertNil(handler.pendingGifts[gems])
    }

    func testFailedGiftKeepsRecipientForRedelivery() {
        succeed(gems)
        stub("POST", "iap/ios/verify", status: 500)
        XCTAssertEqual(result { handler.giftGems(gems, recipientID: recipient, completion: $0) }, false)
        XCTAssertEqual(handler.pendingGifts[gems], recipient)
    }

    func testCancelledGiftDoesNotGiftTheNextOwnPurchase() throws {
        store.purchaseResult = { _ in .error(error: SKError(.paymentCancelled)) }
        XCTAssertEqual(result { handler.giftGems(gems, recipientID: recipient, completion: $0) }, false)
        XCTAssertNil(handler.pendingGifts[gems])

        succeed(gems)
        stubVerifySuccess()
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, true)
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/verify") ?? -1)
        XCTAssertNil(body["gift"])
    }

    func testGiftGemsBlockedLeavesNoPendingGift() {
        let blocked = PurchaseHandler(store: store, defaults: defaults)
        XCTAssertEqual(result { blocked.giftGems(gems, recipientID: recipient, completion: $0) }, false)
        XCTAssertTrue(blocked.pendingGifts.isEmpty)
    }

    // MARK: In-flight transactions

    func testRedeliveredTransactionIsIgnoredWhileItsPurchaseIsVerified() throws {
        succeed(gems, id: "txn-busy")
        stubVerifySuccess(delay: 0.5)
        let done = expectation(description: "purchase")
        handler.purchaseGems(gems) { _ in done.fulfill() }

        handler.handleUnfinished(transaction: FakeTransaction(gems, id: "txn-busy"), user: try user(), receiptData: Data())
        wait(for: [done], timeout: 5)
        drain()
        XCTAssertEqual(requestedPaths.filter { $0 == "POST iap/ios/verify" }.count, 1)
        XCTAssertEqual(store.finished, ["txn-busy"])
    }

    func testTransactionIsHandledAgainOncePurchaseFinished() throws {
        succeed(gems, id: "txn-1")
        stub("POST", "iap/ios/verify", status: 500)
        XCTAssertEqual(result { handler.purchaseGems(gems, completion: $0) }, false)

        stubVerifySuccess()
        handler.handleUnfinished(transaction: FakeTransaction(gems, id: "txn-1"), user: try user(), receiptData: Data())
        waitForFinished(1)
        XCTAssertEqual(store.finished, ["txn-1"])
    }

    // MARK: Unfinished transactions

    private func waitForFinished(_ count: Int, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while store.finished.count < count && Date() < deadline {
            drain(0.05)
        }
    }

    func testFailedTransactionIsFinished() throws {
        handler.handleUnfinished(transaction: FakeTransaction(gems, state: .failed), user: try user(), receiptData: Data())
        XCTAssertEqual(store.finished, ["txn-1"])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testPendingTransactionsAreLeftAlone() throws {
        for state in [SKPaymentTransactionState.purchasing, .deferred] {
            handler.handleUnfinished(transaction: FakeTransaction(gems, state: state), user: try user(), receiptData: Data())
        }
        handler.handleUnfinished(transaction: FakeTransaction("unknown.product"), user: try user(), receiptData: Data())
        drain()
        XCTAssertTrue(store.finished.isEmpty)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testUnfinishedGemPurchaseIsVerifiedAndFinished() throws {
        stubVerifySuccess()
        handler.handleUnfinished(transaction: FakeTransaction(gems, state: .restored), user: try user(), receiptData: Data("r".utf8))
        waitForFinished(1)
        XCTAssertEqual(store.finished, ["txn-1"])
    }

    func testUnfinishedGemPurchaseStaysOpenWhenServerFails() throws {
        stub("POST", "iap/ios/verify", status: 500)
        handler.handleUnfinished(transaction: FakeTransaction(gems), user: try user(), receiptData: Data())
        waitForRequests(1)
        drain()
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testUnfinishedGiftSubscriptionUsesPendingRecipient() throws {
        stub("POST", "iap/ios/norenew-subscribe")
        handler.pendingGifts[giftMonth] = recipient
        handler.handleUnfinished(transaction: FakeTransaction(giftMonth), user: try user(), receiptData: Data())
        waitForFinished(1)
        XCTAssertEqual(store.finished, ["txn-1"])
        XCTAssertNil(handler.pendingGifts[giftMonth])
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/norenew-subscribe") ?? -1)
        XCTAssertEqual(body["sku"] as? String, giftMonth)
        XCTAssertEqual((body["gift"] as? [String: Any])?["uuid"] as? String, recipient)
    }

    func testUnfinishedGiftSubscriptionWithoutRecipientStaysOpen() throws {
        handler.handleUnfinished(transaction: FakeTransaction(giftMonth), user: try user(), receiptData: Data())
        drain()
        XCTAssertTrue(store.finished.isEmpty)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: Unfinished subscriptions

    private func assertSubscriptionApplied(_ transaction: SKPaymentTransaction, user: UserProtocol, file: StaticString = #filePath, line: UInt = #line) {
        stub("POST", "iap/ios/subscribe")
        store.entitlements = [transaction.payment.productIdentifier]
        handler.handleUnfinished(transaction: transaction, user: user, receiptData: Data())
        waitForFinished(1)
        XCTAssertEqual(store.finished, [transaction.transactionIdentifier], file: file, line: line)
        XCTAssertTrue(requestedPaths.contains("POST iap/ios/subscribe"), "\(requestedPaths)", file: file, line: line)
    }

    private func assertSubscriptionIgnored(_ transaction: SKPaymentTransaction, user: UserProtocol, file: StaticString = #filePath, line: UInt = #line) {
        store.entitlements = [transaction.payment.productIdentifier]
        handler.handleUnfinished(transaction: transaction, user: user, receiptData: Data())
        drain()
        XCTAssertTrue(store.finished.isEmpty, file: file, line: line)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "\(requestedPaths)", file: file, line: line)
    }

    func testSubscriptionAppliedForUnsubscribedUser() throws {
        assertSubscriptionApplied(FakeTransaction(monthly), user: try user())
    }

    func testSubscriptionAppliedOverGiftedSubscription() throws {
        let gifted = try user(plan: #""customerId":"Gift","planId":"basic_earned","dateCreated":"2024-01-01T00:00:00Z""#)
        XCTAssertTrue(gifted.isSubscribed)
        assertSubscriptionApplied(FakeTransaction(monthly), user: gifted)
    }

    func testSubscriptionAppliedWhenPlanHasNoCreationDate() throws {
        let user = try user(plan: #""customerId":"orig-1","planId":"basic_earned""#)
        XCTAssertTrue(user.isSubscribed)
        assertSubscriptionApplied(FakeTransaction(monthly), user: user)
    }

    func testPlanChangeOfSameAppleSubscriptionIsApplied() throws {
        let original = FakeTransaction(monthly, id: "orig-1")
        assertSubscriptionApplied(FakeTransaction(threeMonths, id: "txn-2", original: original), user: try subscribedUser())
    }

    func testRenewalOfSamePlanIsIgnored() throws {
        let original = FakeTransaction(monthly, id: "orig-1")
        assertSubscriptionIgnored(FakeTransaction(monthly, id: "txn-2", original: original), user: try subscribedUser())
    }

    func testOriginalTransactionOfActiveSubscriberIsIgnored() throws {
        assertSubscriptionIgnored(FakeTransaction(threeMonths, id: "orig-1"), user: try subscribedUser())
    }

    func testSubscriptionOfOtherAppleAccountIsIgnored() throws {
        let original = FakeTransaction(threeMonths, id: "someone-else")
        assertSubscriptionIgnored(FakeTransaction(threeMonths, id: "txn-2", original: original), user: try subscribedUser())
    }

    func testEndedSubscriptionIsFinishedWithoutActivating() throws {
        store.entitlements = []
        handler.handleUnfinished(transaction: FakeTransaction(monthly), user: try user(), receiptData: Data())
        waitForFinished(1)
        XCTAssertEqual(store.finished, ["txn-1"])
        XCTAssertFalse(requestedPaths.contains("POST iap/ios/subscribe"))
    }

    func testActiveSubscriptionIDsOnlyListsSubscriptions() async {
        store.entitlements = [gems, monthly, giftMonth, threeMonths]
        let ids = await handler.activeSubscriptionIDs()
        XCTAssertEqual(ids, [monthly, threeMonths])
    }

    // MARK: Buying a subscription

    func testPurchaseSubscriptionActivatesAndFinishes() throws {
        succeed(monthly)
        stub("POST", "iap/ios/subscribe")
        XCTAssertEqual(result { handler.purchaseSubscription(monthly, completion: $0) }, true)
        XCTAssertEqual(store.finished, ["txn-1"])
        XCTAssertEqual(store.purchases.first?.username, "")
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/subscribe") ?? -1)
        XCTAssertEqual(body["sku"] as? String, monthly)
        XCTAssertEqual(body["receipt"] as? String, Data("receipt".utf8).base64EncodedString())
    }

    func testPurchaseSubscriptionKeepsTransactionWhenServerFails() {
        succeed(monthly)
        stub("POST", "iap/ios/subscribe", status: 500)
        XCTAssertEqual(result { handler.purchaseSubscription(monthly, completion: $0) }, false)
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testPurchaseSubscriptionFailsWithoutReceipt() {
        succeed(monthly)
        store.receiptResult = .error(error: .noReceiptData)
        XCTAssertEqual(result { handler.purchaseSubscription(monthly, completion: $0) }, false)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testPurchaseSubscriptionStoreErrorAndDeferredFail() {
        store.purchaseResult = { _ in .error(error: SKError(.paymentNotAllowed)) }
        XCTAssertEqual(result { handler.purchaseSubscription(monthly, completion: $0) }, false)
        let id = monthly
        store.purchaseResult = { [unowned self] _ in .deferred(purchase: self.details(id)) }
        XCTAssertEqual(result { handler.purchaseSubscription(monthly, completion: $0) }, false)
        XCTAssertEqual(store.receiptFetches, 0)
    }

    func testSecondActivationWhileOneRunsIsRejected() {
        stub("POST", "iap/ios/subscribe", delay: 0.5)
        let first = expectation(description: "first")
        var firstResult: Bool?
        handler.activateSubscription(monthly, receipt: Data()) { firstResult = $0; first.fulfill() }
        XCTAssertEqual(result { handler.activateSubscription(monthly, receipt: Data(), completion: $0) }, false)
        wait(for: [first], timeout: 5)
        XCTAssertEqual(firstResult, true)
        XCTAssertEqual(requestedPaths.filter { $0 == "POST iap/ios/subscribe" }.count, 1)
    }

    func testActivationCanRunAgainAfterFailure() {
        stub("POST", "iap/ios/subscribe", status: 500)
        XCTAssertEqual(result { handler.activateSubscription(monthly, receipt: Data(), completion: $0) }, false)
        UserRepository.lastSubscriptionCall = nil
        stub("POST", "iap/ios/subscribe")
        XCTAssertEqual(result { handler.activateSubscription(monthly, receipt: Data(), completion: $0) }, true)
    }

    func testActivationThrottledByRepositoryFails() {
        UserRepository.lastSubscriptionCall = Date()
        XCTAssertEqual(result { handler.activateSubscription(monthly, receipt: Data(), completion: $0) }, false)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        // The lock is released again, so a later activation goes through
        UserRepository.lastSubscriptionCall = nil
        stub("POST", "iap/ios/subscribe")
        XCTAssertEqual(result { handler.activateSubscription(monthly, receipt: Data(), completion: $0) }, true)
    }

    // MARK: Gifting a subscription

    func testNoRenewSubscriptionNeedsRecipient() {
        XCTAssertEqual(result { handler.activateNoRenewSubscription(giftMonth, receipt: Data(), recipientID: nil, completion: $0) }, false)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertNil(handler.pendingGifts[giftMonth])
    }

    func testNoRenewSubscriptionFailureKeepsRecipient() {
        stub("POST", "iap/ios/norenew-subscribe", status: 500)
        XCTAssertEqual(result { handler.activateNoRenewSubscription(giftMonth, receipt: Data(), recipientID: recipient, completion: $0) }, false)
        XCTAssertEqual(handler.pendingGifts[giftMonth], recipient)
    }

    func testGiftRecipientSurvivesAppRestart() throws {
        handler.pendingGifts[giftMonth] = recipient
        let relaunched = AllowedPurchaseHandler(store: store, defaults: defaults)
        stub("POST", "iap/ios/norenew-subscribe")
        relaunched.handleUnfinished(transaction: FakeTransaction(giftMonth), user: try user(), receiptData: Data())
        waitForFinished(1)
        XCTAssertEqual(store.finished, ["txn-1"])
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/norenew-subscribe") ?? -1)
        XCTAssertEqual((body["gift"] as? [String: Any])?["uuid"] as? String, recipient)
        XCTAssertNil(AllowedPurchaseHandler(store: store, defaults: defaults).pendingGifts[giftMonth])
    }

    func testGiftSubscriptionSucceedsOnlyAfterServerActivates() throws {
        succeed(giftMonth)
        stub("POST", "iap/ios/norenew-subscribe")
        XCTAssertEqual(result { handler.giftSubscription(giftMonth, recipientID: recipient, completion: $0) }, true)
        XCTAssertEqual(store.finished, ["txn-1"])
        XCTAssertNil(handler.pendingGifts[giftMonth])
        let body = try requestBody(requestedPaths.firstIndex(of: "POST iap/ios/norenew-subscribe") ?? -1)
        XCTAssertEqual((body["gift"] as? [String: Any])?["uuid"] as? String, recipient)
    }

    func testGiftSubscriptionServerFailureReportsFailureAndKeepsRecipient() {
        succeed(giftMonth)
        stub("POST", "iap/ios/norenew-subscribe", status: 500)
        XCTAssertEqual(result { handler.giftSubscription(giftMonth, recipientID: recipient, completion: $0) }, false)
        XCTAssertTrue(store.finished.isEmpty)
        XCTAssertEqual(handler.pendingGifts[giftMonth], recipient)
    }

    func testCancelledGiftSubscriptionClearsRecipient() {
        store.purchaseResult = { _ in .error(error: SKError(.paymentCancelled)) }
        XCTAssertEqual(result { handler.giftSubscription(giftMonth, recipientID: recipient, completion: $0) }, false)
        XCTAssertNil(handler.pendingGifts[giftMonth])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: Payment queue

    func testPaymentQueueHandlesEveryTransactionForStoredUser() throws {
        try storeFixtureUser()
        stubVerifySuccess()
        let transactions = [FakeTransaction(gems, id: "a"), FakeTransaction(gems, state: .failed, id: "b")]
        handler.paymentQueue(SKPaymentQueue.default(), updatedTransactions: transactions)
        waitForFinished(2)
        XCTAssertEqual(Set(store.finished.compactMap { $0 }), ["a", "b"])
    }

    func testPaymentQueueDoesNothingWithoutReceipt() throws {
        try storeFixtureUser()
        store.receiptResult = .error(error: .noReceiptData)
        handler.paymentQueue(SKPaymentQueue.default(), updatedTransactions: [FakeTransaction(gems, state: .failed)])
        drain()
        XCTAssertTrue(store.finished.isEmpty)
    }
}
