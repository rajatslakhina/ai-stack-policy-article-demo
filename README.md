# AIStackPolicyKit — a routing policy engine for multi-provider AI stacks on iOS

Companion demo for the article: **[Claude and Gemini Now Plug Into Apple's Foundation Models. The Swap Is One Line. The Decision Isn't.](https://medium.com/p/8fd0910a0be9)**

Apple's Foundation Models framework now accepts any LLM backend — Apple's on-device
model, Private Cloud Compute, or third-party providers like Claude and Gemini plugged
in through the provider protocol. That turns "which model?" from an SDK choice into a
**per-request routing decision** someone has to own. This repo is that decision layer,
expressed as real, tested Swift: a veto-rule policy engine that decides *which provider
is allowed to serve this request — and can explain why*.

## What it shows

- **`StackPolicyEngine`** — evaluates ordered veto rules per provider, ranks the
  survivors, and returns a `RoutingDecision` with a full human-readable **audit trail**
  (including the decision to serve *nothing*, rather than silently downgrade privacy).
- **Rule order is policy** — privacy rules run before capability, context, latency, and
  cost, so an audit trail never says "too expensive" about a provider that should have
  been excluded for privacy. There's a test that pins this.
- **`SensitivityRule`** — regulated data never leaves the device (consent deliberately
  does *not* override this); personal data reaches a third-party cloud only with
  explicit consent; public content runs anywhere.
- **Two ranking strategies** — `privacyFirst` (default: closest locality wins) and
  `latencyFirst`, both with deterministic tie-breaks so registration order never
  changes a decision.
- **A SwiftUI demo app** (`Demo/`) — set sensitivity, capabilities, budgets, and
  consent, and watch the decision and audit trail update live.

## A taste

```swift
let engine = StackPolicyEngine(providers: SampleFleet.providers) // on-device, PCC, Claude, Gemini
let decision = engine.decide(for: InferenceRequest(
    estimatedTokens: 30_000,
    sensitivity: .personal,
    cloudConsentGranted: false
))
// decision.selected → Private Cloud Compute:
// on-device overflows its context window, third-party lacks consent —
// and decision.auditTrail says exactly that, line by line.
```

## How to run it

1. Clone this repo.
2. Open `Demo/Demo.xcodeproj` in Xcode.
3. Pick any iOS Simulator and Build & Run — no other setup. The app consumes the
   library through a local Swift Package reference in the same repo.

## Verification — honest status

- `swift build` and `swift test` were run for real on this exact source (Swift 6.0.3,
  Linux): **23/23 tests passing** — the privacy floor (consent never moves regulated
  data off-device), consent gating, exact missing-capability reporting, context
  exact-fit vs. overflow boundaries, zero-cost-provider vs. zero-ceiling, rule-order
  masking (privacy before cost), deterministic tie-breaks, and the empty-fleet edge case.
- One genuine test defect was caught and fixed during the run (an assertion expected
  the pricier of two eligible third-party providers; the engine was right, the test
  was wrong).
- `Demo/Demo.xcodeproj/project.pbxproj` is hand-authored: brace/paren balance checked
  by script, all 20 object IDs cross-referenced with zero dangling references, shared
  scheme XML-validated. The two demo Swift files pass `swiftc -parse`.
- **Not verified on a live Simulator this run**: this repo was produced by an
  unattended scheduled task, and computer-use access (Xcode/Simulator) is blocked at
  the platform level during scheduled runs — the access request was made and refused
  twice ("can't be approved during a scheduled run"). There are therefore **no
  Simulator screenshots** here, and no claim the app was launched. If Build & Run
  surfaces anything, issues are welcome.

## Design decisions (and rejected alternatives)

- **Veto rules over scoring weights.** A weighted score can quietly trade privacy
  against cost. Vetoes can't — a privacy exclusion is absolute and shows up in the
  audit trail by name. Rejected: a single `score(provider) -> Double`.
- **Consent never overrides the regulated floor.** Rejected: "consent unlocks
  everything" — consent dialogs are not a compliance strategy.
- **First-failing-rule-wins with privacy first.** Rejected: collecting *all* failure
  reasons per provider — richer, but lets a cost message stand next to a privacy
  violation as if they were peers.
- **`RoutingDecision` carries the audit trail.** Rejected: logging inside the engine —
  the caller decides where explanations go (UI, analytics, a compliance record).

## License

MIT
