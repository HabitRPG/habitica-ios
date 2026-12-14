//
//  PurchaseHandler.swift
//  Habitica
//
//  Created by Phillip Thelen on 20.01.18.
//  Copyright © 2018 HabitRPG Inc. All rights reserved.
//

import Foundation
import SwiftyStoreKit
import StoreKit
import Habitica_Models

/// The App Store calls PurchaseHandler makes, so tests can replace them.
protocol PurchaseStore {
    func purchaseProduct(_ productId: String, applicationUsername: String, completion: @escaping (PurchaseResult) -> Void)
    func fetchReceipt(completion: @escaping (FetchReceiptResult) -> Void)
    func finishTransaction(_ transaction: PaymentTransaction)
    /// Product IDs of verified, unrevoked StoreKit entitlements for this Apple ID.
    func currentEntitlementProductIDs() async -> [String]
}

struct SwiftyStoreKitPurchaseStore: PurchaseStore {
    func purchaseProduct(_ productId: String, applicationUsername: String, completion: @escaping (PurchaseResult) -> Void) {
        SwiftyStoreKit.purchaseProduct(productId, quantity: 1, atomically: false, applicationUsername: applicationUsername, completion: completion)
    }

    func fetchReceipt(completion: @escaping (FetchReceiptResult) -> Void) {
        SwiftyStoreKit.fetchReceipt(forceRefresh: false, completion: completion)
    }

    func finishTransaction(_ transaction: PaymentTransaction) {
        SwiftyStoreKit.finishTransaction(transaction)
    }

    func currentEntitlementProductIDs() async -> [String] {
        var identifiers = [String]()
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil {
                identifiers.append(transaction.productID)
            }
        }
        return identifiers
    }
}

class PurchaseHandler: NSObject, SKPaymentTransactionObserver {
    @objc static let shared = PurchaseHandler()

    static let IAPIdentifiers = ["com.habitrpg.ios.Habitica.4gems", "com.habitrpg.ios.Habitica.21gems",
                              "com.habitrpg.ios.Habitica.42gems", "com.habitrpg.ios.Habitica.84gems"
    ]
    static let subscriptionIdentifiers = ["subscription1month", "com.habitrpg.ios.habitica.subscription.3month",
                       "com.habitrpg.ios.habitica.subscription.6month", "com.habitrpg.ios.habitica.subscription.12month"
    ]
    static let noRenewSubscriptionIdentifiers = ["com.habitrpg.ios.habitica.norenew_subscription.1month", "com.habitrpg.ios.habitica.norenew_subscription.3month",
                                          "com.habitrpg.ios.habitica.norenew_subscription.6month", "com.habitrpg.ios.habitica.norenew_subscription.12month"
    ]
    
    static let habiticaSubMapping = [
        "subscription1month": "basic_earned",
        "com.habitrpg.ios.habitica.subscription.3month": "basic_3mo",
        "com.habitrpg.ios.habitica.subscription.6month": "basic_6mo",
        "com.habitrpg.ios.habitica.subscription.12month": "basic_12mo"
    ]
    
    static let subscriptionGroupID = "20345996"

    static let habiticaSubMappingReversed = Dictionary(uniqueKeysWithValues: habiticaSubMapping.map { ($1, $0) })
    
    private let userRepository: UserRepository
    private let store: PurchaseStore
    
    private let defaults: UserDefaults
    private static let pendingGiftsKey = "pendingGifts"

    /// Recipient per product ID. Saved to disk so a purchase redelivered after an app restart still goes to the recipient.
    var pendingGifts: [String: String] {
        didSet {
            defaults.set(pendingGifts, forKey: PurchaseHandler.pendingGiftsKey)
        }
    }
    var wasSubscriptionCancelled: Bool?

    private var inFlightTransactionIdentifiers = Set<String>()

    private var hasCompletionHandler = false
    init(userRepository: UserRepository = UserRepository(), store: PurchaseStore = SwiftyStoreKitPurchaseStore(), defaults: UserDefaults = .standard) {
        self.userRepository = userRepository
        self.store = store
        self.defaults = defaults
        pendingGifts = defaults.dictionary(forKey: PurchaseHandler.pendingGiftsKey) as? [String: String] ?? [:]
        super.init()
    }
    
    /// False when IAPs are blocked (Screen Time, MDM or parental controls).
    var canMakePayments: Bool {
        SKPaymentQueue.canMakePayments()
    }

    @objc
    func completionHandler() {
        if !canMakePayments {
            return
        }
        if hasCompletionHandler {
            return
        }
        hasCompletionHandler = true

        // Workaround for SwiftyStoreKit.completeTransactions not correctly returning consumable IAPs
        SKPaymentQueue.default().add(self)
        SwiftyStoreKit.completeTransactions(atomically: false) { _ in
        }

        // No automatic restore here: it asks for App Store sign-in and shows a system error when the store is blocked.
        // Users restore via the "Restore Purchase" button on the subscription page.
        userRepository.getUser().take(first: 1)
            .on(value: { user in
                if user.isSubscribed && user.purchased?.subscriptionPlan?.dateTerminated == nil && user.purchased?.subscriptionPlan?.paymentMethod == "Apple" {
                    self.checkForCancellation(user: user)
                }
            })
            .start()
    }
    
    func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        if transactions.isEmpty == false {
            for product in transactions {
                logger.log(format: "Purchase: %@", level: .warning, arguments: getVaList([product.payment.productIdentifier]))
            }
        }
        self.store.fetchReceipt { [weak self] result in
            switch result {
            case .success(let receiptData):
                self?.userRepository.getUser().take(first: 1).on(value: { user in
                    for transaction in transactions {
                        self?.handleUnfinished(transaction: transaction, user: user, receiptData: receiptData)
                    }
                }).start()
            case .error(let error):
                self?.handle(error: error)
            }
        }
    }
    
    func handleUnfinished(transaction: SKPaymentTransaction, user: UserProtocol, receiptData: Data) {
        if let transactionIdentifier = transaction.transactionIdentifier, inFlightTransactionIdentifiers.contains(transactionIdentifier) {
            return
        }
        let productIdentifier = transaction.payment.productIdentifier
        if transaction.transactionState == .purchased || transaction.transactionState == .restored {
            if self.isInAppPurchase(productIdentifier) {
                self.activatePurchase(productIdentifier, receipt: receiptData) { status in
                    if status {
                        self.store.finishTransaction(transaction)
                    }
                }
            } else if self.isSubscription(productIdentifier) {
                if !user.isSubscribed || user.purchased?.subscriptionPlan?.dateCreated == nil ||
                    user.purchased?.subscriptionPlan?.isGifted == true ||
                    (user.purchased?.subscriptionPlan?.customerId == transaction.original?.transactionIdentifier
                     && transaction.original?.transactionIdentifier != transaction.transactionIdentifier
                     && PurchaseHandler.habiticaSubMapping[transaction.payment.productIdentifier] != user.purchased?.subscriptionPlan?.planId) {
                    applySubscription(transaction: transaction, receipt: receiptData)
                }
            } else if self.isNoRenewSubscription(productIdentifier) {
                self.activateNoRenewSubscription(productIdentifier, receipt: receiptData, recipientID: self.pendingGifts[productIdentifier]) { status in
                    if status {
                        self.pendingGifts.removeValue(forKey: productIdentifier)
                        self.store.finishTransaction(transaction)
                    }
                }
            }
        } else if transaction.transactionState == .failed {
            self.store.finishTransaction(transaction)
        }
    }
    
    func purchaseGems(_ identifier: String, completion: @escaping (Bool) -> Void) {
        if !isAllowedToMakePurchases() {
            completion(false)
            return
        }
        store.purchaseProduct(identifier, applicationUsername: AuthenticationManager.shared.currentUserId ?? "") { (result) in
            switch result {
            case .success(let product):
                self.markInFlight(product.transaction)
                self.verifyPurchase(product, completion: completion)
            case .error(let error):
                self.pendingGifts.removeValue(forKey: identifier)
                self.handle(error: error)
                completion(false)
            case .deferred:
                completion(false)
            }
        }
    }

    func giftGems(_ identifier: String, recipientID: String, completion: @escaping (Bool) -> Void) {
        if isAllowedToMakePurchases() {
            pendingGifts[identifier] = recipientID
        }
        purchaseGems(identifier, completion: completion)
    }
    
    /// Completes with true only once the server has activated the gift.
    func giftSubscription(_ identifier: String, recipientID: String, completion: @escaping (Bool) -> Void) {
        if !isAllowedToMakePurchases() {
            completion(false)
            return
        }
        pendingGifts[identifier] = recipientID
        store.purchaseProduct(identifier, applicationUsername: "") { result in
            switch result {
            case .success(let product):
                self.markInFlight(product.transaction)
                self.store.fetchReceipt { receiptResult in
                    switch receiptResult {
                    case .success(let receiptData):
                        self.activateNoRenewSubscription(identifier, receipt: receiptData, recipientID: recipientID) { status in
                            if status {
                                self.store.finishTransaction(product.transaction)
                            }
                            self.clearInFlight(product.transaction)
                            completion(status)
                        }
                    case .error(let error):
                        self.handle(error: error)
                        self.clearInFlight(product.transaction)
                        completion(false)
                    }
                }
            case .error(let error):
                // Nothing was charged, so the recipient must not linger
                self.pendingGifts.removeValue(forKey: identifier)
                self.handle(error: error)
                completion(false)
            case .deferred:
                completion(false)
            }
        }
    }

    func purchaseSubscription(_ identifier: String, completion: @escaping (Bool) -> Void) {
        store.purchaseProduct(identifier, applicationUsername: "") { result in
            switch result {
            case .success(let product):
                self.markInFlight(product.transaction)
                // The server validates the receipt with Apple, so the app only forwards it
                self.store.fetchReceipt { receiptResult in
                    switch receiptResult {
                    case .success(let receiptData):
                        self.activateSubscription(identifier, receipt: receiptData) { status in
                            if status {
                                self.store.finishTransaction(product.transaction)
                            }
                            self.clearInFlight(product.transaction)
                            completion(status)
                        }
                    case .error(let error):
                        self.handle(error: error)
                        self.clearInFlight(product.transaction)
                        completion(false)
                    }
                }
            case .error(let error):
                self.handle(error: error)
                completion(false)
            case .deferred:
                completion(false)
            }
        }
    }
    
    func verifyPurchase(_ product: PurchaseDetails, completion: @escaping (Bool) -> Void = { _ in }) {
        self.store.fetchReceipt { result in
            switch result {
            case .success(let receiptData):
                self.activatePurchase(product.productId, receipt: receiptData) { status in
                    if status && product.needsFinishTransaction {
                        self.store.finishTransaction(product.transaction)
                    }
                    self.clearInFlight(product.transaction)
                    completion(status)
                }
            case .error(let error):
                self.handle(error: error)
                logger.log("Receipt verification failed: \(error)", level: .error)
                self.clearInFlight(product.transaction)
                completion(false)
            }
        }
    }
    
    private func markInFlight(_ transaction: PaymentTransaction) {
        if let identifier = transaction.transactionIdentifier {
            inFlightTransactionIdentifiers.insert(identifier)
        }
    }

    private func clearInFlight(_ transaction: PaymentTransaction) {
        if let identifier = transaction.transactionIdentifier {
            inFlightTransactionIdentifiers.remove(identifier)
        }
    }

    func activatePurchase(_ identifier: String, receipt: Data, completion: @escaping (Bool) -> Void) {
        var recipientID: String?
        if let id = pendingGifts[identifier] {
            recipientID = id
        }
        var didFinish = false
        let finish: (Bool) -> Void = { status in
            if didFinish {
                return
            }
            didFinish = true
            completion(status)
        }
        let signal = userRepository.purchaseGems(receipt: ["receipt": receipt.base64EncodedString(options: NSData.Base64EncodingOptions(rawValue: 0))], recipient: recipientID)
        signal.observeValues {[weak self] (result) in
            // nil means the call failed: keep the transaction unfinished so StoreKit redelivers it
            // The server reports a reused receipt as an error with the reason in `message`
            let alreadyUsed = result?.error == "RECEIPT_ALREADY_USED" || result?.message == "RECEIPT_ALREADY_USED"
            if result?.success == true || alreadyUsed {
                if recipientID != nil {
                    self?.pendingGifts.removeValue(forKey: identifier)
                }
                self?.userRepository.retrieveUser(forced: true).observeCompleted {}
                finish(true)
            } else {
                finish(false)
            }
        }
        // Also on interrupted: an already-ended signal (e.g. the throttled Signal.empty) never sends completed
        signal.observe { event in
            if event.isTerminating {
                finish(false)
            }
        }
    }

    func activateNoRenewSubscription(_ identifier: String, receipt: Data, recipientID: String?, completion: @escaping (Bool) -> Void) {
        pendingGifts[identifier] = recipientID
        if recipientID == nil {
            completion(false)
            return
        }
        var didFinish = false
        let finish: (Bool) -> Void = { status in
            if didFinish {
                return
            }
            didFinish = true
            completion(status)
        }
        let signal = userRepository.purchaseNoRenewSubscription(identifier: identifier,
                                                   receipt: ["receipt": receipt.base64EncodedString(options: NSData.Base64EncodingOptions(rawValue: 0))],
                                                   recipient: recipientID)
        signal.observeValues {[weak self] (result) in
            if result != nil {
                self?.pendingGifts.removeValue(forKey: identifier)
                self?.userRepository.retrieveUser(forced: true).observeCompleted {}
                finish(true)
            } else {
                finish(false)
            }
        }
        // Also on interrupted: an already-ended signal (e.g. the throttled Signal.empty) never sends completed
        signal.observe { event in
            if event.isTerminating {
                finish(false)
            }
        }
    }

    func isInAppPurchase(_ identifier: String) -> Bool {
        return PurchaseHandler.IAPIdentifiers.contains(identifier)
    }

    private var isActivatingSubscription = false
    func activateSubscription(_ identifier: String, receipt: Data, completion: @escaping (Bool) -> Void) {
        if isActivatingSubscription {
            completion(false)
            return
        }
        isActivatingSubscription = true
        var didFinish = false
        let finish: (Bool) -> Void = { [weak self] status in
            if didFinish {
                return
            }
            didFinish = true
            self?.isActivatingSubscription = false
            completion(status)
        }
        let signal = userRepository.subscribe(sku: identifier, receipt: receipt.base64EncodedString())
        signal.observeValues { [weak self] _ in
            self?.userRepository.retrieveUser(forced: true).observeCompleted {}
            finish(true)
        }
        // Also on interrupted: an already-ended signal (e.g. the throttled Signal.empty) never sends completed
        signal.observe { event in
            if event.isTerminating {
                finish(false)
            }
        }
    }
    
    func isSubscription(_ identifier: String) -> Bool {
        return  PurchaseHandler.subscriptionIdentifiers.contains(identifier)
    }
    
    func isAllowedToMakePurchases() -> Bool {
        #if DEBUG || targetEnvironment(simulator)
        return false
        #else
        let testinglevel = ConfigRepository.shared.testingLevel
        if HabiticaAppDelegate.isRunningLive() || testinglevel.isTrustworthy {
            return true
        }
        return false
        #endif
    }
    
    func isNoRenewSubscription(_ identifier: String) -> Bool {
        return  PurchaseHandler.noRenewSubscriptionIdentifiers.contains(identifier)
    }
    
    /// Auto-renewable subscriptions StoreKit reports as active for this Apple ID, verified on device.
    func activeSubscriptionIDs() async -> [String] {
        return await store.currentEntitlementProductIDs().filter { isSubscription($0) }
    }
    
    func applySubscription(transaction: SKPaymentTransaction, receipt: Data) {
        let identifier = transaction.payment.productIdentifier
        Task { @MainActor in
            guard await activeSubscriptionIDs().contains(identifier) else {
                // A replayed transaction of a plan that already ended: nothing to activate
                self.store.finishTransaction(transaction)
                return
            }
            activateSubscription(identifier, receipt: receipt) { status in
                if status {
                    self.store.finishTransaction(transaction)
                }
            }
        }
    }
    
    func getRecentSubscriptionRenewal(user: UserProtocol, onResult: @escaping (Product.SubscriptionInfo.RenewalInfo?) -> Void) {
        // Copy what we need now: the user object must not be read after the await
        let searchedID = user.purchased?.subscriptionPlan?.customerId
        let isTerminated = user.purchased?.subscriptionPlan?.dateTerminated != nil
        Task { @MainActor in
            let statuses: [Product.SubscriptionInfo.Status]
            do {
                statuses = try await Product.SubscriptionInfo.status(for: PurchaseHandler.subscriptionGroupID)
            } catch {
                logger.log(error)
                return
            }
            let userStatus = statuses.first { status in
                guard let searchedID = searchedID, case .verified(let transaction) = status.transaction else {
                    return false
                }
                return String(transaction.originalID) == searchedID || String(transaction.id) == searchedID
            }
            // The Apple plan behind this Habitica subscription has ended, so end it on the server too
            if let status = userStatus, status.state == .expired || status.state == .revoked {
                if !isTerminated {
                    userRepository.cancelSubscription().observeCompleted {}
                }
                wasSubscriptionCancelled = true
                return
            }
            var latestRenewalInfo: Product.SubscriptionInfo.RenewalInfo?
            for status in statuses {
                guard case .verified(let renewalInfo) = status.renewalInfo else {
                    continue
                }
                if let latest = latestRenewalInfo, renewalInfo.recentSubscriptionStartDate <= latest.recentSubscriptionStartDate {
                    continue
                }
                latestRenewalInfo = renewalInfo
            }
            onResult(latestRenewalInfo)
        }
    }
    
    private func checkForCancellation(user: UserProtocol) {
        getRecentSubscriptionRenewal(user: user) { latestRenewalInfo in
            if let renewalInfo = latestRenewalInfo {
                if PurchaseHandler.shouldCancel(willAutoRenew: renewalInfo.willAutoRenew, expirationReason: renewalInfo.expirationReason,
                                                isInBillingRetry: renewalInfo.isInBillingRetry) {
                    self.userRepository.cancelSubscription().observeCompleted {
                        self.wasSubscriptionCancelled = true
                    }
                }
            }
        }
    }
    
    /// Whether the Apple renewal state means the Habitica subscription should be cancelled.
    static func shouldCancel(willAutoRenew: Bool, expirationReason: Product.SubscriptionInfo.RenewalInfo.ExpirationReason?, isInBillingRetry: Bool) -> Bool {
        let isCancelled = expirationReason != nil && expirationReason != .billingError
        return !willAutoRenew || isCancelled || (expirationReason == .billingError && !isInBillingRetry)
    }

    private func handle(error: SKError) {
        logger.record(error: error)
    }
    
    private func handle(error: ReceiptError) {
        logger.record(error: error)
    }
}
