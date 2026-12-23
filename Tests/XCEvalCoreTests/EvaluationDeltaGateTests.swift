import Foundation
import Testing

@testable import XCEvalCore

@Test("Delta gates compare candidate minus baseline explicitly")
func deltaGate() throws {
    let baseline = try EvaluationArtifact(
        data: Data(
            """
            {
              "results": [],
              "summary": [
                {"Mean of Accuracy": {"value": 0.8}}
              ]
            }
            """.utf8
        )
    )
    let candidate = try EvaluationArtifact(
        data: Data(
            """
            {
              "results": [],
              "summary": [
                {"Mean of Accuracy": {"value": 0.9}}
              ]
            }
            """.utf8
        )
    )

    let result = try EvaluationDeltaGateRule(
        "Mean of Accuracy>=0.09"
    ).evaluate(baseline: baseline, candidate: candidate)

    #expect(result.passed)
    #expect(EvaluationGateRule.approximatelyEqual(result.delta, 0.1))
    #expect(result.baseline == 0.8)
    #expect(result.candidate == 0.9)
}

/// Mirrors how the framework saves one aggregate repeated across groups.
private func groupedArtifact(train: Double, holdout: Double) throws -> EvaluationArtifact {
    let operation = #""operation": {"type": "mean", "metric": "Accuracy"}"#
    return try EvaluationArtifact(
        data: Data(
            """
            {
              "results": [],
              "summary": [{
                "Mean of Accuracy": {"value": \(train), "group": "Train", \(operation)},
                "Mean of Accuracy.1": {"value": \(holdout), "group": "Holdout", \(operation)}
              }]
            }
            """.utf8
        )
    )
}

@Test("Gates select a repeated metric by group")
func groupedGate() throws {
    let baseline = try groupedArtifact(train: 0.9, holdout: 0.2)
    let candidate = try groupedArtifact(train: 0.9, holdout: 0.1)

    #expect(try EvaluationGateRule("Train/Mean of Accuracy>=0.5").evaluate(in: candidate).passed)
    #expect(try !EvaluationGateRule("Holdout/Mean of Accuracy>=0.5").evaluate(in: candidate).passed)
    #expect(try EvaluationGateRule("Holdout/Accuracy==0.1").evaluate(in: candidate).passed)
    #expect(try EvaluationGateRule("Mean of Accuracy.1==0.1").evaluate(in: candidate).passed)
    #expect(
        try !EvaluationDeltaGateRule("Holdout/Mean of Accuracy>=0")
            .evaluate(baseline: baseline, candidate: candidate).passed
    )
}

@Test("A repeated metric needs a group, and every name offered works")
func ambiguousGateSuggestionsWork() throws {
    let artifact = try groupedArtifact(train: 0.9, holdout: 0.1)
    var suggestions: [String] = []
    do {
        _ = try EvaluationGateRule("Mean of Accuracy>=0").evaluate(in: artifact)
        Issue.record("Expected an ambiguous metric.")
    } catch EvaluationGateError.ambiguousMetric(_, let names) {
        suggestions = names
    }
    #expect(suggestions == ["Train/Mean of Accuracy", "Holdout/Mean of Accuracy"])
    let values = try suggestions.map {
        try EvaluationGateRule("\($0)>=0").evaluate(in: artifact).actual
    }
    #expect(values == [0.9, 0.1])
}

@Test("A metric whose own name ends in a number is not a repeat")
func numberedMetricNameIsNotRepeat() throws {
    let artifact = try EvaluationArtifact(
        data: Data(
            """
            {"results": [], "summary": [{
              "Mean of V1": {"value": 0.9, "operation": {"type": "mean", "metric": "V1"}},
              "Mean of V1.1": {"value": 0.1, "operation": {"type": "mean", "metric": "V1.1"}}
            }]}
            """.utf8
        )
    )
    #expect(try EvaluationGateRule("Mean of V1>=0.5").evaluate(in: artifact).passed)
    #expect(try !EvaluationGateRule("Mean of V1.1>=0.5").evaluate(in: artifact).passed)
}
