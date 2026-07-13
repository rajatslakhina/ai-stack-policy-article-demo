import Foundation

/// How eligible providers are ordered once every rule has had its veto.
public enum ProviderRanking: String, Sendable, CaseIterable {
    /// Prefer the closest locality first (on-device, then private cloud, then
    /// third-party), breaking ties by cost, then latency, then id. This is the
    /// default on purpose: data that never leaves the device is the only
    /// privacy guarantee that needs no paperwork.
    case privacyFirst
    /// Prefer the lowest typical latency, breaking ties by locality, then cost,
    /// then id. For interactive surfaces where a spinner is a product defect.
    case latencyFirst

    func areInIncreasingOrder(_ a: ModelProvider, _ b: ModelProvider) -> Bool {
        switch self {
        case .privacyFirst:
            if a.locality != b.locality { return a.locality < b.locality }
            if a.costPerMillionTokens != b.costPerMillionTokens { return a.costPerMillionTokens < b.costPerMillionTokens }
            if a.typicalLatencyMs != b.typicalLatencyMs { return a.typicalLatencyMs < b.typicalLatencyMs }
            return a.id < b.id
        case .latencyFirst:
            if a.typicalLatencyMs != b.typicalLatencyMs { return a.typicalLatencyMs < b.typicalLatencyMs }
            if a.locality != b.locality { return a.locality < b.locality }
            if a.costPerMillionTokens != b.costPerMillionTokens { return a.costPerMillionTokens < b.costPerMillionTokens }
            return a.id < b.id
        }
    }
}

/// The decision layer for a multi-provider AI stack.
///
/// Given a set of registered providers and an ordered rule list, `decide(for:)`
/// answers the question an engineering lead actually owns once Foundation Models
/// accepts any backend: *which provider is allowed to serve this request, and
/// can we explain why?* Every decision carries a full audit trail — including
/// the decision to serve nothing at all.
public struct StackPolicyEngine: Sendable {
    public let providers: [ModelProvider]
    public let rules: [any RoutingRule]
    public let ranking: ProviderRanking

    /// Rule order is policy: privacy vetoes are evaluated before capability,
    /// fit, latency, and cost, so an audit trail never says "too expensive"
    /// about a provider that should have been excluded for privacy.
    public static var defaultRules: [any RoutingRule] {
        [SensitivityRule(), CapabilityRule(), ContextWindowRule(), LatencyBudgetRule(), CostCeilingRule()]
    }

    public init(
        providers: [ModelProvider],
        rules: [any RoutingRule] = StackPolicyEngine.defaultRules,
        ranking: ProviderRanking = .privacyFirst
    ) {
        self.providers = providers
        self.rules = rules
        self.ranking = ranking
    }

    public func decide(for request: InferenceRequest) -> RoutingDecision {
        var audit: [String] = []
        audit.append("Routing \(request.sensitivity.rawValue) request (~\(request.estimatedTokens) tokens) across \(providers.count) provider(s), ranking: \(ranking.rawValue)")

        guard !providers.isEmpty else {
            audit.append("No providers registered — nothing to route to.")
            return RoutingDecision(selected: nil, rankedCandidates: [], exclusions: [], auditTrail: audit)
        }

        var eligible: [ModelProvider] = []
        var exclusions: [Exclusion] = []

        for provider in providers {
            var excludedBy: Exclusion?
            for rule in rules {
                if let reason = rule.evaluate(request, against: provider) {
                    excludedBy = Exclusion(provider: provider, reason: reason, ruleName: rule.name)
                    break // first failing rule wins; order is policy
                }
            }
            if let exclusion = excludedBy {
                exclusions.append(exclusion)
                audit.append("EXCLUDED \(provider.displayName) [\(exclusion.ruleName)]: \(exclusion.reason.description)")
            } else {
                eligible.append(provider)
            }
        }

        let ranked = eligible.sorted(by: ranking.areInIncreasingOrder)
        for (index, provider) in ranked.enumerated() {
            audit.append("RANK \(index + 1): \(provider.displayName) (\(provider.locality.rawValue), ~\(provider.typicalLatencyMs)ms, $\(provider.costPerMillionTokens)/Mtok)")
        }

        if let winner = ranked.first {
            audit.append("SELECTED \(winner.displayName)")
        } else {
            audit.append("NO PROVIDER QUALIFIES — request must be refused or renegotiated (relax budget, request consent, or shrink context).")
        }

        return RoutingDecision(selected: ranked.first, rankedCandidates: ranked, exclusions: exclusions, auditTrail: audit)
    }
}

/// Sample fleet used by the demo app and tests: one on-device model, one
/// private-cloud model, and two third-party providers plugged in the way the
/// Foundation Models provider protocol now allows.
public enum SampleFleet {
    public static var providers: [ModelProvider] {
        [
            ModelProvider(
                id: "apple-on-device",
                displayName: "Apple on-device (3B)",
                locality: .onDevice,
                capabilities: [.guidedGeneration, .toolCalling],
                maxContextTokens: 8_192,
                costPerMillionTokens: 0,
                typicalLatencyMs: 180
            ),
            ModelProvider(
                id: "apple-pcc",
                displayName: "Private Cloud Compute",
                locality: .privateCloud,
                capabilities: [.guidedGeneration, .toolCalling, .longContext],
                maxContextTokens: 64_000,
                costPerMillionTokens: 0,
                typicalLatencyMs: 650
            ),
            ModelProvider(
                id: "claude",
                displayName: "Claude (FM adapter)",
                locality: .thirdPartyCloud,
                capabilities: [.guidedGeneration, .toolCalling, .longContext, .multimodalInput],
                maxContextTokens: 200_000,
                costPerMillionTokens: 9.0,
                typicalLatencyMs: 900
            ),
            ModelProvider(
                id: "gemini",
                displayName: "Gemini (FM adapter)",
                locality: .thirdPartyCloud,
                capabilities: [.guidedGeneration, .toolCalling, .longContext, .multimodalInput],
                maxContextTokens: 1_000_000,
                costPerMillionTokens: 7.0,
                typicalLatencyMs: 850
            )
        ]
    }
}
