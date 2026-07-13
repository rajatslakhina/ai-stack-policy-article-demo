import XCTest
@testable import AIStackPolicyKit

final class StackPolicyEngineTests: XCTestCase {

    // MARK: End-to-end routing

    func testRegulatedRequestRoutesOnDeviceOnly() {
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 2_000,
            sensitivity: .regulated,
            cloudConsentGranted: true // consent must not matter
        ))

        XCTAssertEqual(decision.selected?.id, "apple-on-device")
        XCTAssertEqual(decision.rankedCandidates.count, 1)
        XCTAssertEqual(decision.exclusions.count, 3)
        XCTAssertTrue(decision.exclusions.allSatisfy { $0.ruleName == "sensitivity" })
    }

    func testRegulatedPlusUnmetCapabilitySelectsNothingWithFullAudit() {
        // Regulated data + a capability the on-device model lacks: the only
        // honest answer is "no provider", not a silent privacy downgrade.
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 2_000,
            sensitivity: .regulated,
            requiredCapabilities: [.multimodalInput]
        ))

        XCTAssertNil(decision.selected)
        XCTAssertTrue(decision.rankedCandidates.isEmpty)
        XCTAssertEqual(decision.exclusions.count, 4)
        XCTAssertTrue(decision.auditTrail.contains { $0.contains("NO PROVIDER QUALIFIES") })
    }

    func testPersonalWithoutConsentPrefersPrivateCloudWhenOnDeviceCannot() {
        // Long-context personal request: on-device overflows, third-party needs
        // consent, so Private Cloud Compute is the defensible middle.
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 30_000,
            sensitivity: .personal,
            cloudConsentGranted: false
        ))

        XCTAssertEqual(decision.selected?.id, "apple-pcc")
    }

    func testConsentUnlocksThirdPartyForPersonalData() {
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 150_000, // only third-party windows fit
            sensitivity: .personal,
            cloudConsentGranted: true
        ))

        XCTAssertEqual(decision.selected?.locality, .thirdPartyCloud)
        // Both third-party windows fit at 150k; the cheaper one ($7/Mtok) wins the tie.
        XCTAssertEqual(decision.selected?.id, "gemini")
    }

    // MARK: Ranking

    func testPrivacyFirstRankingPrefersOnDeviceEvenWhenCloudIsFasterOnPaper() {
        let fast = ModelProvider(id: "cloud", displayName: "cloud", locality: .thirdPartyCloud,
                                 capabilities: [], maxContextTokens: 100_000, costPerMillionTokens: 1, typicalLatencyMs: 50)
        let local = ModelProvider(id: "local", displayName: "local", locality: .onDevice,
                                  capabilities: [], maxContextTokens: 8_000, costPerMillionTokens: 0, typicalLatencyMs: 400)
        let engine = StackPolicyEngine(providers: [fast, local], ranking: .privacyFirst)
        let decision = engine.decide(for: InferenceRequest(estimatedTokens: 100, sensitivity: .publicContent))

        XCTAssertEqual(decision.selected?.id, "local")
    }

    func testLatencyFirstRankingPrefersFastestEligible() {
        let fast = ModelProvider(id: "cloud", displayName: "cloud", locality: .thirdPartyCloud,
                                 capabilities: [], maxContextTokens: 100_000, costPerMillionTokens: 1, typicalLatencyMs: 50)
        let local = ModelProvider(id: "local", displayName: "local", locality: .onDevice,
                                  capabilities: [], maxContextTokens: 8_000, costPerMillionTokens: 0, typicalLatencyMs: 400)
        let engine = StackPolicyEngine(providers: [fast, local], ranking: .latencyFirst)
        let decision = engine.decide(for: InferenceRequest(estimatedTokens: 100, sensitivity: .publicContent))

        XCTAssertEqual(decision.selected?.id, "cloud")
    }

    func testTieBreakIsDeterministicById() {
        func clone(_ id: String) -> ModelProvider {
            ModelProvider(id: id, displayName: id, locality: .thirdPartyCloud,
                          capabilities: [], maxContextTokens: 10_000, costPerMillionTokens: 5, typicalLatencyMs: 500)
        }
        // Same locality, cost, latency — only ids differ. Order of registration must not matter.
        let forward = StackPolicyEngine(providers: [clone("alpha"), clone("beta")])
        let backward = StackPolicyEngine(providers: [clone("beta"), clone("alpha")])
        let request = InferenceRequest(estimatedTokens: 100, sensitivity: .publicContent)

        XCTAssertEqual(forward.decide(for: request).selected?.id, "alpha")
        XCTAssertEqual(backward.decide(for: request).selected?.id, "alpha")
    }

    func testCheaperThirdPartyWinsTieWithinSameLocality() {
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 500_000, // only gemini's 1M window fits
            sensitivity: .publicContent
        ))
        XCTAssertEqual(decision.selected?.id, "gemini")

        // At 150k tokens both third-party providers fit; cheaper one must rank first.
        let both = engine.decide(for: InferenceRequest(estimatedTokens: 150_000, sensitivity: .publicContent))
        XCTAssertEqual(both.rankedCandidates.map(\.id), ["gemini", "claude"])
    }

    // MARK: Rule ordering

    func testFirstFailingRuleWinsSoPrivacyMasksCost() {
        // A provider failing both sensitivity and cost must be reported as a
        // privacy exclusion — an audit trail saying "too expensive" about a
        // provider that was never allowed to see the data is a compliance bug.
        let pricey = ModelProvider(id: "pricey", displayName: "pricey", locality: .thirdPartyCloud,
                                   capabilities: [], maxContextTokens: 100_000, costPerMillionTokens: 100, typicalLatencyMs: 100)
        let engine = StackPolicyEngine(providers: [pricey])
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 100_000,
            sensitivity: .regulated,
            costCeilingUSD: 0.000001
        ))

        XCTAssertEqual(decision.exclusions.count, 1)
        XCTAssertEqual(decision.exclusions[0].ruleName, "sensitivity")
    }

    // MARK: Edge cases

    func testEmptyProviderListProducesExplicitAudit() {
        let engine = StackPolicyEngine(providers: [])
        let decision = engine.decide(for: InferenceRequest(estimatedTokens: 10, sensitivity: .publicContent))

        XCTAssertNil(decision.selected)
        XCTAssertTrue(decision.rankedCandidates.isEmpty)
        XCTAssertTrue(decision.exclusions.isEmpty)
        XCTAssertTrue(decision.auditTrail.contains { $0.contains("No providers registered") })
    }

    func testEveryExcludedProviderAppearsInAuditTrail() {
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(
            estimatedTokens: 2_000,
            sensitivity: .regulated
        ))

        for exclusion in decision.exclusions {
            XCTAssertTrue(
                decision.auditTrail.contains { $0.contains(exclusion.provider.displayName) },
                "\(exclusion.provider.displayName) missing from audit trail"
            )
        }
    }

    func testSelectedProviderIsAlwaysFirstRankedCandidate() {
        let engine = StackPolicyEngine(providers: SampleFleet.providers)
        let decision = engine.decide(for: InferenceRequest(estimatedTokens: 1_000, sensitivity: .publicContent))
        XCTAssertEqual(decision.selected?.id, decision.rankedCandidates.first?.id)
    }
}
