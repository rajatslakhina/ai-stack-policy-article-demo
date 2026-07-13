import SwiftUI
import AIStackPolicyKit

/// Interactive playground for `StackPolicyEngine`: describe a request in policy
/// terms and watch the routing decision — and its audit trail — update live.
struct PolicyDemoView: View {
    @State private var sensitivity: DataSensitivity = .personal
    @State private var estimatedTokens: Double = 2_000
    @State private var needsMultimodal = false
    @State private var needsLongContext = false
    @State private var latencyBudgetEnabled = false
    @State private var latencyBudgetMs: Double = 500
    @State private var cloudConsentGranted = false
    @State private var ranking: ProviderRanking = .privacyFirst

    private var request: InferenceRequest {
        var capabilities: Set<ModelCapability> = []
        if needsMultimodal { capabilities.insert(.multimodalInput) }
        if needsLongContext { capabilities.insert(.longContext) }
        return InferenceRequest(
            estimatedTokens: Int(estimatedTokens),
            sensitivity: sensitivity,
            requiredCapabilities: capabilities,
            latencyBudgetMs: latencyBudgetEnabled ? Int(latencyBudgetMs) : nil,
            cloudConsentGranted: cloudConsentGranted
        )
    }

    private var decision: RoutingDecision {
        StackPolicyEngine(providers: SampleFleet.providers, ranking: ranking)
            .decide(for: request)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Request") {
                    Picker("Data sensitivity", selection: $sensitivity) {
                        ForEach(DataSensitivity.allCases, id: \.self) {
                            Text($0.rawValue.capitalized)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Estimated tokens: \(Int(estimatedTokens).formatted())")
                        Slider(value: $estimatedTokens, in: 100...500_000)
                    }
                    Toggle("Needs multimodal input", isOn: $needsMultimodal)
                    Toggle("Needs long context", isOn: $needsLongContext)
                    Toggle("Latency budget", isOn: $latencyBudgetEnabled)
                    if latencyBudgetEnabled {
                        VStack(alignment: .leading) {
                            Text("Budget: \(Int(latencyBudgetMs)) ms")
                            Slider(value: $latencyBudgetMs, in: 100...2_000)
                        }
                    }
                    Toggle("User consented to third-party cloud", isOn: $cloudConsentGranted)
                    Picker("Ranking", selection: $ranking) {
                        ForEach(ProviderRanking.allCases, id: \.self) {
                            Text($0.rawValue)
                        }
                    }
                }

                Section("Decision") {
                    if let winner = decision.selected {
                        Label(winner.displayName, systemImage: "checkmark.seal.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                    } else {
                        Label("No provider qualifies", systemImage: "xmark.octagon.fill")
                            .font(.headline)
                            .foregroundStyle(.red)
                    }
                    ForEach(decision.rankedCandidates) { provider in
                        HStack {
                            Text(provider.displayName)
                            Spacer()
                            Text(provider.locality.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Audit trail") {
                    ForEach(Array(decision.auditTrail.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(line.hasPrefix("EXCLUDED") ? .red : .primary)
                    }
                }
            }
            .navigationTitle("AI Stack Policy")
        }
    }
}

#Preview {
    PolicyDemoView()
}
