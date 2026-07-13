import Foundation

/// How sensitive the data inside an inference request is.
///
/// This is the axis a routing policy actually has to defend in a privacy review —
/// not "which SDK are we using", but "whose machine is this text allowed to touch".
public enum DataSensitivity: String, Sendable, CaseIterable, Comparable {
    /// Content already public or with no user data attached (marketing copy, docs).
    case publicContent = "public"
    /// Anything derived from a specific user: messages, notes, history.
    case personal = "personal"
    /// Health, financial, or otherwise regulated data. Never leaves the device.
    case regulated = "regulated"

    private var rank: Int {
        switch self {
        case .publicContent: return 0
        case .personal: return 1
        case .regulated: return 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// Where a provider physically executes. Privacy policy cares about locality,
/// not vendor branding — a "private cloud" and a third-party API are different
/// trust boundaries even when both are "the cloud".
public enum ProviderLocality: String, Sendable, CaseIterable, Comparable {
    case onDevice
    /// Attested, stateless compute under the platform vendor's control
    /// (e.g. Apple Private Cloud Compute).
    case privateCloud
    /// Any external provider reached over the network (e.g. Claude or Gemini
    /// plugged in through the Foundation Models provider protocol).
    case thirdPartyCloud

    private var rank: Int {
        switch self {
        case .onDevice: return 0
        case .privateCloud: return 1
        case .thirdPartyCloud: return 2
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// Capabilities a request can require from a provider.
public enum ModelCapability: String, Sendable, CaseIterable, Comparable {
    case toolCalling
    case guidedGeneration
    case multimodalInput
    case longContext

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A model backend registered with the policy engine.
public struct ModelProvider: Sendable, Identifiable, Hashable {
    public let id: String
    public let displayName: String
    public let locality: ProviderLocality
    public let capabilities: Set<ModelCapability>
    public let maxContextTokens: Int
    /// Blended USD cost per million tokens. Zero for on-device.
    public let costPerMillionTokens: Double
    /// Typical end-to-end latency for a short completion, in milliseconds.
    public let typicalLatencyMs: Int

    public init(
        id: String,
        displayName: String,
        locality: ProviderLocality,
        capabilities: Set<ModelCapability>,
        maxContextTokens: Int,
        costPerMillionTokens: Double,
        typicalLatencyMs: Int
    ) {
        self.id = id
        self.displayName = displayName
        self.locality = locality
        self.capabilities = capabilities
        self.maxContextTokens = max(0, maxContextTokens)
        self.costPerMillionTokens = max(0, costPerMillionTokens)
        self.typicalLatencyMs = max(0, typicalLatencyMs)
    }
}

/// One inference request, described in policy terms.
public struct InferenceRequest: Sendable {
    public let estimatedTokens: Int
    public let sensitivity: DataSensitivity
    public let requiredCapabilities: Set<ModelCapability>
    /// If set, providers whose typical latency exceeds this are excluded.
    public let latencyBudgetMs: Int?
    /// If set, providers whose estimated cost for this request exceeds this are excluded.
    public let costCeilingUSD: Double?
    /// Whether the user has explicitly consented to third-party cloud processing
    /// for personal data. Irrelevant for public content; never sufficient for regulated data.
    public let cloudConsentGranted: Bool

    public init(
        estimatedTokens: Int,
        sensitivity: DataSensitivity,
        requiredCapabilities: Set<ModelCapability> = [],
        latencyBudgetMs: Int? = nil,
        costCeilingUSD: Double? = nil,
        cloudConsentGranted: Bool = false
    ) {
        self.estimatedTokens = max(0, estimatedTokens)
        self.sensitivity = sensitivity
        self.requiredCapabilities = requiredCapabilities
        self.latencyBudgetMs = latencyBudgetMs
        self.costCeilingUSD = costCeilingUSD
        self.cloudConsentGranted = cloudConsentGranted
    }

    /// Estimated USD cost of running this request on a given provider.
    public func estimatedCost(on provider: ModelProvider) -> Double {
        Double(estimatedTokens) / 1_000_000 * provider.costPerMillionTokens
    }
}

/// Why a provider was ruled out for a request. Every exclusion is explainable —
/// a routing decision you can't explain is a routing decision you can't defend.
public enum ExclusionReason: Sendable, Equatable, CustomStringConvertible {
    case sensitivityForbidsLocality(DataSensitivity, ProviderLocality)
    case consentWithheld
    case missingCapabilities(Set<ModelCapability>)
    case contextOverflow(needed: Int, available: Int)
    case latencyBudgetExceeded(typicalMs: Int, budgetMs: Int)
    case costCeilingExceeded(estimatedUSD: Double, ceilingUSD: Double)

    public var description: String {
        switch self {
        case let .sensitivityForbidsLocality(sensitivity, locality):
            return "\(sensitivity.rawValue) data may not run on \(locality.rawValue)"
        case .consentWithheld:
            return "user has not consented to third-party cloud processing of personal data"
        case let .missingCapabilities(missing):
            let names = missing.sorted().map(\.rawValue).joined(separator: ", ")
            return "missing required capabilities: \(names)"
        case let .contextOverflow(needed, available):
            return "request needs ~\(needed) tokens but context window is \(available)"
        case let .latencyBudgetExceeded(typical, budget):
            return "typical latency \(typical)ms exceeds budget \(budget)ms"
        case let .costCeilingExceeded(estimated, ceiling):
            return String(format: "estimated cost $%.4f exceeds ceiling $%.4f", estimated, ceiling)
        }
    }
}

/// A provider that was excluded, and the first rule that excluded it.
public struct Exclusion: Sendable {
    public let provider: ModelProvider
    public let reason: ExclusionReason
    public let ruleName: String
}

/// The engine's full, auditable answer for one request.
public struct RoutingDecision: Sendable {
    /// The provider this request should run on, or nil if nothing qualifies.
    public let selected: ModelProvider?
    /// All eligible providers, best first.
    public let rankedCandidates: [ModelProvider]
    /// Every provider that was ruled out, with the reason.
    public let exclusions: [Exclusion]
    /// Human-readable trace of how the decision was reached.
    public let auditTrail: [String]
}
