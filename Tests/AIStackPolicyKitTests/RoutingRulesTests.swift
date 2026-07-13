import XCTest
@testable import AIStackPolicyKit

final class RoutingRulesTests: XCTestCase {

    private func provider(
        id: String = "p",
        locality: ProviderLocality = .onDevice,
        capabilities: Set<ModelCapability> = [.guidedGeneration],
        maxContext: Int = 8_192,
        cost: Double = 0,
        latency: Int = 200
    ) -> ModelProvider {
        ModelProvider(
            id: id,
            displayName: id,
            locality: locality,
            capabilities: capabilities,
            maxContextTokens: maxContext,
            costPerMillionTokens: cost,
            typicalLatencyMs: latency
        )
    }

    // MARK: SensitivityRule

    func testRegulatedDataExcludesPrivateCloudAndThirdParty() {
        let rule = SensitivityRule()
        let request = InferenceRequest(estimatedTokens: 100, sensitivity: .regulated, cloudConsentGranted: true)

        XCTAssertNil(rule.evaluate(request, against: provider(locality: .onDevice)))
        XCTAssertEqual(
            rule.evaluate(request, against: provider(locality: .privateCloud)),
            .sensitivityForbidsLocality(.regulated, .privateCloud)
        )
        XCTAssertEqual(
            rule.evaluate(request, against: provider(locality: .thirdPartyCloud)),
            .sensitivityForbidsLocality(.regulated, .thirdPartyCloud)
        )
    }

    func testConsentDoesNotOverrideRegulatedFloor() {
        // Deliberate policy: consent never moves regulated data off-device.
        let rule = SensitivityRule()
        let request = InferenceRequest(estimatedTokens: 10, sensitivity: .regulated, cloudConsentGranted: true)
        XCTAssertNotNil(rule.evaluate(request, against: provider(locality: .thirdPartyCloud)))
    }

    func testPersonalDataNeedsConsentForThirdPartyOnly() {
        let rule = SensitivityRule()
        let withoutConsent = InferenceRequest(estimatedTokens: 10, sensitivity: .personal, cloudConsentGranted: false)
        let withConsent = InferenceRequest(estimatedTokens: 10, sensitivity: .personal, cloudConsentGranted: true)

        XCTAssertNil(rule.evaluate(withoutConsent, against: provider(locality: .onDevice)))
        XCTAssertNil(rule.evaluate(withoutConsent, against: provider(locality: .privateCloud)))
        XCTAssertEqual(rule.evaluate(withoutConsent, against: provider(locality: .thirdPartyCloud)), .consentWithheld)
        XCTAssertNil(rule.evaluate(withConsent, against: provider(locality: .thirdPartyCloud)))
    }

    func testPublicContentRunsAnywhere() {
        let rule = SensitivityRule()
        let request = InferenceRequest(estimatedTokens: 10, sensitivity: .publicContent)
        for locality in ProviderLocality.allCases {
            XCTAssertNil(rule.evaluate(request, against: provider(locality: locality)))
        }
    }

    // MARK: CapabilityRule

    func testMissingCapabilitiesAreNamedExactly() {
        let rule = CapabilityRule()
        let request = InferenceRequest(
            estimatedTokens: 10,
            sensitivity: .publicContent,
            requiredCapabilities: [.toolCalling, .multimodalInput]
        )
        let reason = rule.evaluate(request, against: provider(capabilities: [.toolCalling]))
        XCTAssertEqual(reason, .missingCapabilities([.multimodalInput]))
    }

    func testNoRequiredCapabilitiesAlwaysPasses() {
        let rule = CapabilityRule()
        let request = InferenceRequest(estimatedTokens: 10, sensitivity: .publicContent)
        XCTAssertNil(rule.evaluate(request, against: provider(capabilities: [])))
    }

    // MARK: ContextWindowRule

    func testContextOverflowExcludesAndExactFitPasses() {
        let rule = ContextWindowRule()
        let exact = InferenceRequest(estimatedTokens: 8_192, sensitivity: .publicContent)
        let over = InferenceRequest(estimatedTokens: 8_193, sensitivity: .publicContent)

        XCTAssertNil(rule.evaluate(exact, against: provider(maxContext: 8_192)))
        XCTAssertEqual(
            rule.evaluate(over, against: provider(maxContext: 8_192)),
            .contextOverflow(needed: 8_193, available: 8_192)
        )
    }

    // MARK: LatencyBudgetRule

    func testLatencyBudgetOnlyAppliesWhenSet() {
        let rule = LatencyBudgetRule()
        let unbudgeted = InferenceRequest(estimatedTokens: 10, sensitivity: .publicContent)
        let budgeted = InferenceRequest(estimatedTokens: 10, sensitivity: .publicContent, latencyBudgetMs: 300)

        XCTAssertNil(rule.evaluate(unbudgeted, against: provider(latency: 5_000)))
        XCTAssertNil(rule.evaluate(budgeted, against: provider(latency: 300)))
        XCTAssertEqual(
            rule.evaluate(budgeted, against: provider(latency: 301)),
            .latencyBudgetExceeded(typicalMs: 301, budgetMs: 300)
        )
    }

    // MARK: CostCeilingRule

    func testZeroCostProviderPassesZeroCeiling() {
        let rule = CostCeilingRule()
        let request = InferenceRequest(estimatedTokens: 1_000_000, sensitivity: .publicContent, costCeilingUSD: 0)
        XCTAssertNil(rule.evaluate(request, against: provider(cost: 0)))
        XCTAssertEqual(
            rule.evaluate(request, against: provider(cost: 5.0)),
            .costCeilingExceeded(estimatedUSD: 5.0, ceilingUSD: 0)
        )
    }

    func testCostScalesWithEstimatedTokens() {
        let request = InferenceRequest(estimatedTokens: 500_000, sensitivity: .publicContent)
        XCTAssertEqual(request.estimatedCost(on: provider(cost: 8.0)), 4.0, accuracy: 0.0001)
    }

    // MARK: Input clamping

    func testNegativeInputsAreClampedToZero() {
        let clamped = ModelProvider(
            id: "x", displayName: "x", locality: .onDevice, capabilities: [],
            maxContextTokens: -5, costPerMillionTokens: -1, typicalLatencyMs: -10
        )
        XCTAssertEqual(clamped.maxContextTokens, 0)
        XCTAssertEqual(clamped.costPerMillionTokens, 0)
        XCTAssertEqual(clamped.typicalLatencyMs, 0)

        let request = InferenceRequest(estimatedTokens: -100, sensitivity: .publicContent)
        XCTAssertEqual(request.estimatedTokens, 0)
    }
}
