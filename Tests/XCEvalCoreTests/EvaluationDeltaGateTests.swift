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
private func groupedArtifact(_ groups: (name: String?, value: Double)...) throws -> EvaluationArtifact {
    let entries = groups.enumerated().map { index, entry in
        let group = entry.name.map { #""group": "\#($0)", "# } ?? ""
        return """
            "Mean of Accuracy\(index == 0 ? "" : ".\(index)")": {"value": \(entry.value), \
            \(group)"operation": {"type": "mean", "metric": "Accuracy"}}
            """
    }
    return try EvaluationArtifact(
        data: Data(#"{"results": [], "summary": [{\#(entries.joined(separator: ","))}]}"#.utf8)
    )
}

private func suggestions(_ body: () throws -> Void) -> [String]? {
    do {
        try body()
    } catch EvaluationGateError.ambiguousMetric(_, let names) {
        return names
    } catch {}
    return nil
}

@Test("Gates select a repeated metric by group")
func groupedGate() throws {
    let baseline = try groupedArtifact(("Train", 0.9), ("Holdout", 0.2))
    let candidate = try groupedArtifact(("Train", 0.9), ("Holdout", 0.1))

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
    let artifact = try groupedArtifact(("Train", 0.9), ("Holdout", 0.1))
    let names = suggestions {
        _ = try EvaluationGateRule("Mean of Accuracy>=0").evaluate(in: artifact)
    }
    #expect(names == ["Train/Mean of Accuracy", "Holdout/Mean of Accuracy"])
    let values = try names?.map {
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

@Test("A delta rule never compares two different groups")
func deltaGateKeepsGroupsApart() throws {
    let baseline = try groupedArtifact(("A", 0.9), ("B", 0.2))
    let candidate = try groupedArtifact(("New", 0.5), ("A", 0.8), ("B", 0.3))

    let names = suggestions {
        _ = try EvaluationDeltaGateRule("Mean of Accuracy.1>=0")
            .evaluate(baseline: baseline, candidate: candidate)
    }
    #expect(names == ["A/Mean of Accuracy", "B/Mean of Accuracy"])
    #expect(
        try !EvaluationDeltaGateRule("A/Mean of Accuracy>=0")
            .evaluate(baseline: baseline, candidate: candidate).passed
    )
    #expect(
        try EvaluationDeltaGateRule("B/Mean of Accuracy>=0")
            .evaluate(baseline: baseline, candidate: candidate).passed
    )
}

@Test("A delta rule never compares a group with the whole run")
func deltaGateKeepsOverallValueApart() throws {
    let candidate = try groupedArtifact((nil, 0.55), ("A", 0.6), ("B", 0.5))
    let groups = try groupedArtifact(("A", 0.9), ("B", 0.5))
    let oneGroup = try groupedArtifact(("A", 0.9))

    let names = suggestions {
        _ = try EvaluationDeltaGateRule("Mean of Accuracy.1>=0")
            .evaluate(baseline: groups, candidate: candidate)
    }
    #expect(names == ["A/Mean of Accuracy", "B/Mean of Accuracy"])
    for baseline in [groups, oneGroup] {
        #expect(throws: EvaluationGateError.self) {
            try EvaluationDeltaGateRule("Mean of Accuracy>=0")
                .evaluate(baseline: baseline, candidate: candidate)
        }
    }
}

@Test("An ambiguous name is not suggested again")
func ambiguousNameIsNotSuggested() throws {
    let artifact = try groupedArtifact((nil, 0.9), (nil, 0.1))
    let names = suggestions {
        _ = try EvaluationGateRule("Mean of Accuracy>=0").evaluate(in: artifact)
    }
    #expect(names == ["Mean of Accuracy.1"])
}

@Test("Numbered names without operation data stay separate metrics")
func numberedNamesWithoutOperationStaySeparate() throws {
    let artifact = try EvaluationArtifact(
        data: Data(
            #"{"results": [], "summary": [{"V1": {"value": 0.9}, "V1.1": {"value": 0.1}}]}"#.utf8
        )
    )
    #expect(try EvaluationGateRule("V1==0.9").evaluate(in: artifact).passed)
    #expect(try EvaluationGateRule("V1.1==0.1").evaluate(in: artifact).passed)
}

@Test("A delta rule names the baseline when its value is not a number")
func deltaGateNamesNonNumericBaseline() throws {
    let baseline = try EvaluationArtifact(
        data: Data(#"{"results": [], "summary": [{"V1": {"value": null}}]}"#.utf8)
    )
    let candidate = try EvaluationArtifact(
        data: Data(#"{"results": [], "summary": [{"V1": {"value": 0.9}}]}"#.utf8)
    )
    let error = #expect(throws: EvaluationGateError.self) {
        try EvaluationDeltaGateRule("V1>=0").evaluate(baseline: baseline, candidate: candidate)
    }
    #expect(error?.localizedDescription.contains("'V1 (baseline)'") == true)
}

@Test("A custom aggregate in several groups needs a group")
func customAggregateNeedsGroup() throws {
    let operation = ##""operation": {"type": "custom", "label": "P90 of Latency"}"##
    let artifact = try EvaluationArtifact(
        data: Data(
            """
            {"results": [], "summary": [{
              "P90 of Latency": {"value": 0.9, "group": "Train", \(operation)},
              "P90 of Latency.1": {"value": 0.1, "group": "Holdout", \(operation)}
            }]}
            """.utf8
        )
    )
    let names = suggestions {
        _ = try EvaluationGateRule("P90 of Latency>=0.5").evaluate(in: artifact)
    }
    #expect(names == ["Train/P90 of Latency", "Holdout/P90 of Latency"])
    #expect(try EvaluationGateRule("Holdout/P90 of Latency==0.1").evaluate(in: artifact).passed)
}
