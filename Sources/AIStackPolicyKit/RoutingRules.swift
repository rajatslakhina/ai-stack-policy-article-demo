import Foundation

/// One veto-style policy rule. A rule either excludes a provider for a request
/// (returning the reason) or stays silent. Rules are evaluated in order and the
/// first exclusion wins, so put the rules you'd defend first — privacy before cost.
public protocol RoutingRule: Sendable {
    var name: String { get }
    func evaluate(_ request: InferenceRequest, against provider: ModelProvider) -> ExclusionReason?
}

/// Privacy floor. Regulated data never leaves the device — consent does not
/// override this, deliberately: consent dialogs are not a compliance strategy.
/// Personal data may reach a third-party cloud only with explicit consent.
public struct SensitivityRule: RoutingRule {
    public let name = "sensitivity"
    public init() {}

    public func evaluate(_ request: InferenceRequest, against provider: ModelProvider) -> ExclusionReason? {
        switch request.sensitivity {
        case .publicContent:
            return nil
        case .personal:
            if provider.locality == .thirdPartyCloud && !request.cloudConsentGranted {
                return .consentWithheld
            }
            return nil
        case .regulated:
            if provider.locality != .onDevice {
                return .sensitivityForbidsLocality(.regulated, provider.locality)
            }
            return nil
        }
    }
}

/// A provider must offer every capability the request requires.
public struct CapabilityRule: RoutingRule {
    public let name = "capability"
    public init() {}

    public func evaluate(_ request: InferenceRequest, against provider: ModelProvider) -> ExclusionReason? {
        let missing = request.requiredCapabilities.subtracting(provider.capabilities)
        guard missing.isEmpty else { return .missingCapabilities(missing) }
        return nil
    }
}

/// The request has to fit in the provider's context window.
public struct ContextWindowRule: RoutingRule {
    public let name = "contextWindow"
    public init() {}

    public func evaluate(_ request: InferenceRequest, against provider: ModelProvider) -> ExclusionReason? {
        guard request.estimatedTokens > provider.maxContextTokens else { return nil }
        return .contextOverflow(needed: request.estimatedTokens, available: provider.maxContextTokens)
    }
}

/// If the request carries a latency budget, providers typically slower than it are out.
public struct LatencyBudgetRule: RoutingRule {
    public let name = "latencyBudget"
    public init() {}

    public func evaluate(_ request: InferenceRequest, against provider: ModelProvider) -> ExclusionReason? {
        guard let budget = request.latencyBudgetMs else { return nil }
        guard provider.typicalLatencyMs > budget else { return nil }
        return .latencyBudgetExceeded(typicalMs: provider.typicalLatencyMs, budgetMs: budget)
    }
}

/// If the request carries a cost ceiling, providers whose estimated cost
/// exceeds it are out. On-device providers cost zero and always pass.
public struct CostCeilingRule: RoutingRule {
    public let name = "costCeiling"
    public init() {}

    public func evaluate(_ request: InferenceRequest, against provider: ModelProvider) -> ExclusionReason? {
        guard let ceiling = request.costCeilingUSD else { return nil }
        let estimated = request.estimatedCost(on: provider)
        guard estimated > ceiling else { return nil }
        return .costCeilingExceeded(estimatedUSD: estimated, ceilingUSD: ceiling)
    }
}
