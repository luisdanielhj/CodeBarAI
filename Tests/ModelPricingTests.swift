import Foundation

/// Checks API list prices used for the Cost screen. No logs or network.
@main
nonisolated struct ModelPricingTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }

    static func cost(_ model: String, _ tokens: TokenCounts) -> Double? {
        ModelPricing.cost(of: UsageEntry(key: UUID().uuidString, date: Date(), source: .codex, model: model, tokens: tokens))
    }

    static func close(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }

    static func main() {
        // 100K fresh input, 50K cached, 10K output, 20K cache write.
        let short = TokenCounts(input: 100_000, output: 10_000, cacheRead: 50_000, cacheWrite: 20_000)
        expect(close(cost("gpt-6.3-astra", short), 0.8 + 0.02 + 0.4 + 0.2), "GPT-6.3 Astra uses $8 / $0.40 / $40, $10 cache writes")
        expect(close(cost("gpt-6.3-astra-2026-12-11", short), 1.42), "Dated GPT-6.3 Astra IDs share its price")
        expect(close(cost("gpt-6.2-astra", short), 1.42), "GPT-6.2 Astra has the same price")

        // 250K fresh + 50K cached = 300K prompt, above the 272K threshold.
        let long = TokenCounts(input: 250_000, output: 10_000, cacheRead: 50_000)
        expect(close(cost("gpt-6.3-astra", long), 4 + 0.04 + 0.6), "Prompts over 272K bill entirely at $16 / $0.80 / $60")
        let edge = TokenCounts(input: 272_000, output: 0)
        expect(close(cost("gpt-6.3-astra", edge), 2.176), "Exactly 272K stays at the standard rate")

        expect(close(cost("gpt-6-astra", TokenCounts(input: 1_000_000, output: 0)), 10), "GPT-6 Astra keeps its own price")
        expect(ModelPricing.displayName(for: "gpt-6.3-astra") == "GPT-6.3 Astra", "Show a readable model name")
        print("PASS: GPT-6.3 and GPT-6.2 Astra standard and long-context prices, older Astra unchanged, display name")
    }
}
