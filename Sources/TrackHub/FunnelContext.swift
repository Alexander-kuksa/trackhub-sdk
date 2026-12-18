import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

/// Non-personal product analytics metadata. This never grants an entitlement.
/// Keep a separate value for each checkout, including simultaneous checkouts.
public struct TrackHubFunnelContext: Sendable, Equatable {
    public enum Outcome: String, Sendable { case pending, cancelled, failed, success, restored }

    public let feature, placement, funnel, step, acquisition, variant, paywall: String?
    public let sku, plan, offer, attempt: String?
    public let outcome: Outcome?

    public init(feature: String? = nil, placement: String? = nil, funnel: String? = nil,
                step: String? = nil, acquisition: String? = nil, variant: String? = nil,
                paywall: String? = nil, sku: String? = nil, plan: String? = nil,
                offer: String? = nil, attempt: String? = nil, outcome: Outcome? = nil) {
        self.feature = feature
        self.placement = placement
        self.funnel = funnel
        self.step = step
        self.acquisition = acquisition
        self.variant = variant
        self.paywall = paywall
        self.sku = sku
        self.plan = plan
        self.offer = offer
        self.attempt = attempt
        self.outcome = outcome
    }

    static func valid(_ value: String, max: Int = 64, event: Bool = false) -> Bool {
        guard (1...max).contains(value.utf8.count) else { return false }
        for (index, byte) in value.utf8.enumerated() {
            switch byte {
            case 48...57, 65...90, 97...122: continue
            case 45, 46, 95: if index == 0 { return false }
            case 58: if index == 0 || event { return false }
            default: return false
            }
        }
        return true
    }

    func parameters(order: String? = nil, product: String? = nil) -> [String: Any]? {
        let labels: [String: String?] = [
            "feature": feature, "placement": placement, "funnel": funnel,
            "step": step, "acquisition": acquisition, "variant": variant,
            "paywall": paywall, "sku": sku, "plan": plan, "offer": offer,
            "attempt": attempt, "outcome": outcome?.rawValue
        ]
        var result: [String: Any] = ["v": 1, "wrapper": "swift_" + TrackHub.sdkVersion]
        for (key, value) in labels {
            guard let value else { continue }
            guard Self.valid(value, max: key == "sku" ? 256 : 64) else { return nil }
            result[key] = value
        }
        if let order {
            guard let product, attempt != nil, (sku == nil || sku == product),
                  outcome == nil || outcome == .success,
                  Self.valid(order, max: 256), Self.valid(product, max: 256) else { return nil }
            result["order"] = order
            result["sku"] = product
            result["outcome"] = "success"
        }
        return result
    }

    func eventParameters(_ name: String) -> [String: Any]? {
        guard Self.valid(name, event: true), name != "th_order_context",
              placement != nil || (name != "pw_shown" && name != "purchase_cta_tapped") else { return nil }
        return parameters()
    }
}

extension TrackHub {
    /// Supports custom placements without changing the legacy enum. Returns
    /// validation status only. Delivery still uses the normal native queue.
    @discardableResult
    public static func trackFunnelEvent(
        _ name: String, context: TrackHubFunnelContext,
        callbackParams: [String: Any] = [:], partnerParams: [String: Any] = [:],
        adAttributionTarget: AdAttributionConversionTarget = .all,
        conversionTag: String? = nil, deduplicationId: String? = nil
    ) -> Bool {
        guard partnerParams["th_funnel"] == nil, let metadata = context.eventParameters(name) else { return false }
        var internalParams = partnerParams
        internalParams["th_funnel"] = metadata
        trackEvent(name, callbackParams: callbackParams, partnerParams: internalParams,
                   adAttributionTarget: adAttributionTarget, conversionTag: conversionTag,
                   deduplicationId: deduplicationId)
        return true
    }

    /// Only use after a verified, successful purchase. Observe each order
    /// independently. Never finish a StoreKit transaction on the host's behalf.
    @discardableResult
    public static func trackPurchaseObserved(
        transactionId: String, productId: String, context: TrackHubFunnelContext
    ) -> Bool {
        guard let params = context.parameters(order: transactionId, product: productId) else { return false }
        trackPurchaseObserved(transactionId: transactionId, productId: productId)
        trackEvent("th_order_context", partnerParams: ["th_funnel": params],
                   deduplicationId: transactionId)
        return true
    }

    #if canImport(StoreKit)
    @available(iOS 15.0, macOS 12.0, *)
    @discardableResult
    public static func trackPurchaseObserved(_ transaction: StoreKit.Transaction,
                                             context: TrackHubFunnelContext) -> Bool {
        trackPurchaseObserved(transactionId: String(transaction.id), productId: transaction.productID,
                              context: context)
    }
    #endif
}
