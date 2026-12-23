import Foundation
import Testing
import XCEvalCore
import XCEvalFormat

@testable import XCEvalCLI

@Test("The output of a failed gate decodes with its reason")
func failedGateOutputDecodes() throws {
    let artifact = try EvaluationArtifact(
        data: Data(
            """
            {
              "results": [
                {"Accuracy": {"kind": "pass", "value": true}, "SubjectInferenceError": null},
                {"Accuracy": {"kind": "ignore", "value": null}, "SubjectInferenceError": "Offline"}
              ],
              "summary": [{
                "Mean of Accuracy": {
                  "value": 1, "operation": {"type": "mean", "metric": "Accuracy"}
                }
              }]
            }
            """.utf8
        )
    )
    let payload = GatePayload(
        artifact: artifact,
        results: [try EvaluationGateRule("Mean of Accuracy>=0.9").evaluate(in: artifact)],
        findings: GateFindings(
            artifact: artifact,
            baseline: nil,
            allowsRunErrors: false,
            acceptance: "Pass --allow-run-errors to accept this."
        )
    )

    let document = try XCEvalDocumentDecoder.decode(JSONEncoder().encode(payload))
    guard case .gate(let gate) = document else {
        Issue.record("Expected a gate document.")
        return
    }
    #expect(!gate.passed)
    #expect(gate.errors?.first?.contains("1 sample(s) threw") == true)
    #expect(gate.errors?.first?.contains("--allow-run-errors") == true)
    #expect(gate.warnings?.count == 1)
    #expect(gate.coverage?.first?.coveredSamples == 1)
    #expect(gate.coverage?.first?.totalSamples == 2)
}
