import CryptoKit
import Foundation
import XCEvalFormat

public struct EvaluationMetricProfile: Codable, Equatable, Sendable {
    public let name: String
    public let evaluatorKinds: [String]
    public let sampleCount: Int
    public let passCount: Int
    public let failCount: Int
    public let scoreCount: Int
    public let ignoredCount: Int
    public let rationaleCount: Int
    public let numericCount: Int
    public let minimum: Double?
    public let maximum: Double?
    public let mean: Double?
    public let median: Double?
    public let variance: Double?
    public let standardDeviation: Double?
    public let numericValues: [Double]
}

public struct EvaluationDatasetRecord: Codable, Equatable, Sendable {
    public let sampleIndex: Int
    public let prompt: String?
    public let response: JSONValue?
    public let expected: JSONValue?
    public let input: JSONValue?
}

public struct EvaluationDatasetPair: Codable, Equatable, Sendable {
    public let input: String
    public let response: String
}

public enum EvaluationValidationSeverity: String, Codable, Sendable {
    case error
    case warning
}

public struct EvaluationValidationIssue: Codable, Equatable, Sendable {
    public let severity: EvaluationValidationSeverity
    public let code: String
    public let message: String
    public let sampleIndex: Int?
    public let metric: String?

    public init(
        severity: EvaluationValidationSeverity,
        code: String,
        message: String,
        sampleIndex: Int? = nil,
        metric: String? = nil
    ) {
        self.severity = severity
        self.code = code
        self.message = message
        self.sampleIndex = sampleIndex
        self.metric = metric
    }
}

public struct EvaluationValidationReport: Codable, Equatable, Sendable {
    public let issues: [EvaluationValidationIssue]

    public var errorCount: Int {
        issues.count { $0.severity == .error }
    }

    public var warningCount: Int {
        issues.count { $0.severity == .warning }
    }

    public var isValid: Bool {
        errorCount == 0
    }
}

/// How many samples of a run have a value for the metric behind an aggregate.
///
/// Rows do not name their group, so the counts for a grouped aggregate are
/// those of the whole run.
public struct EvaluationSampleCoverage: Codable, Equatable, Sendable {
    public let metric: String
    public let coveredSamples: Int
    public let totalSamples: Int
}

extension EvaluationArtifact {
    public var metricProfiles: [EvaluationMetricProfile] {
        var metrics: [String: [EvaluationSampleMetric]] = [:]
        for sample in samples {
            for metric in sample.metrics {
                metrics[metric.name, default: []].append(metric)
            }
        }

        return metrics.keys.sorted().map { name in
            let values = metrics[name] ?? []
            let numericValues = values.compactMap(\.value?.doubleValue)
            let total = numericValues.reduce(0, +)
            let mean =
                numericValues.isEmpty
                ? nil
                : total / Double(numericValues.count)
            let variance = mean.map { mean in
                guard numericValues.count > 1 else { return 0.0 }
                let squaredDifferences = numericValues.reduce(0.0) {
                    partialResult,
                    value in
                    let difference = value - mean
                    return partialResult + difference * difference
                }
                return squaredDifferences
                    / Double(numericValues.count - 1)
            }
            return EvaluationMetricProfile(
                name: name,
                evaluatorKinds: Array(
                    Set(values.compactMap(\.evaluatorKind))
                ).sorted(),
                sampleCount: values.count,
                passCount: values.count {
                    $0.kind == "pass" && !$0.failed
                },
                failCount: values.count { $0.failed },
                scoreCount: values.count { $0.kind == "score" },
                ignoredCount: values.count { $0.kind == "ignore" },
                rationaleCount: values.count { $0.rationale != nil },
                numericCount: numericValues.count,
                minimum: numericValues.min(),
                maximum: numericValues.max(),
                mean: mean,
                median: median(of: numericValues),
                variance: variance,
                standardDeviation: variance.map(sqrt),
                numericValues: numericValues
            )
        }
    }

    public var datasetRecords: [EvaluationDatasetRecord] {
        samples.map { sample in
            EvaluationDatasetRecord(
                sampleIndex: sample.index,
                prompt: sample.prompt,
                response: sample.responseValue,
                expected: sample.expectedValue,
                input: sample.input
            )
        }
    }

    public var datasetPairs: [EvaluationDatasetPair] {
        samples.compactMap { sample in
            guard
                let prompt = sample.prompt,
                let response = sample.responseText
            else {
                return nil
            }
            return EvaluationDatasetPair(input: prompt, response: response)
        }
    }

    /// Describes samples and evaluators that threw, or `nil` when none did.
    ///
    /// The framework leaves these samples out of every aggregate metric. A
    /// clean run has no saved counts, so the rows decide when they are missing.
    public var runErrorSummary: String? {
        let samples = samples
        let counts = [
            (
                "sample(s) threw instead of producing a response",
                savedRunErrorCount("inferenceFailureCount"),
                samples.reduce(0) { $0 + $1.errorCount(in: "SubjectInferenceError") }
            ),
            (
                "evaluator call(s) threw",
                savedRunErrorCount("evaluatorFailureCount"),
                samples.reduce(0) { $0 + $1.errorCount(in: "EvaluatorErrors") }
            )
        ].compactMap { label, saved, counted in
            max(saved, counted) > 0 ? "\(max(saved, counted)) \(label)" : nil
        }
        guard !counts.isEmpty else { return nil }
        return counts.joined(separator: " and ")
            + " in a run of \(samples.count) sample(s); aggregate metrics leave them out."
    }

    private func savedRunErrorCount(_ key: String) -> Int {
        root["runErrors"]?[key]?.doubleValue.flatMap(Int.init(exactly:)) ?? 0
    }

    /// Metrics and earlier results that the run asked for and did not find.
    public var runWarnings: [String] {
        [
            ("Metrics not found", "metricsNotFound"),
            ("Prior results not found", "priorResultsNotFound")
        ].compactMap { label, key in
            guard let names = root["runErrors"]?[key]?.arrayValue, !names.isEmpty else {
                return nil
            }
            let list = names.map { $0.stringValue ?? $0.canonicalJSONString }
            return "\(label): \(list.joined(separator: ", "))."
        }
    }

    /// Counts the samples with a value behind an aggregate, or returns `nil`
    /// when the aggregate does not name a metric that the rows contain.
    public func sampleCoverage(ofAggregate name: String) -> EvaluationSampleCoverage? {
        let aggregates = summaries.filter { $0.name == name }
        guard let source = aggregates.first?.sourceMetric,
            aggregates.allSatisfy({ $0.sourceMetric == source })
        else {
            return nil
        }
        let samples = samples
        let metrics = samples.compactMap { sample in
            sample.metrics.first { $0.name == source }
        }
        guard !metrics.isEmpty else { return nil }
        return EvaluationSampleCoverage(
            metric: name,
            coveredSamples: metrics.count { $0.kind != "ignore" },
            totalSamples: samples.count
        )
    }

    public func validate() -> EvaluationValidationReport {
        EvaluationValidationReport(
            issues:
                metadataValidationIssues
                + resultValidationIssues
                + metricValidationIssues
        )
    }

    private var metadataValidationIssues: [EvaluationValidationIssue] {
        var issues: [EvaluationValidationIssue] = []
        if evaluationID?.isEmpty != false {
            issues.append(
                EvaluationValidationIssue(
                    severity: .warning,
                    code: "missing_evaluation_id",
                    message: "The artifact has no evaluationID."
                )
            )
        }
        if resultID?.isEmpty != false {
            issues.append(
                EvaluationValidationIssue(
                    severity: .warning,
                    code: "missing_result_id",
                    message: "The artifact has no resultID."
                )
            )
        }
        if let durationInMilliseconds, durationInMilliseconds < 0 {
            issues.append(
                EvaluationValidationIssue(
                    severity: .error,
                    code: "negative_duration",
                    message: "durationInMilliseconds must not be negative."
                )
            )
        }
        return issues
    }

    private var resultValidationIssues: [EvaluationValidationIssue] {
        var issues: [EvaluationValidationIssue] = []
        if rawResultCount != samples.count {
            let invalidCount = rawResultCount - samples.count
            issues.append(
                EvaluationValidationIssue(
                    severity: .error,
                    code: "invalid_sample_rows",
                    message: """
                        \(invalidCount) result row(s) are not JSON objects.
                        """
                )
            )
        }
        if let runErrorSummary {
            issues.append(
                EvaluationValidationIssue(
                    severity: .warning,
                    code: "run_errors",
                    message: runErrorSummary
                )
            )
        }
        if samples.isEmpty {
            issues.append(
                EvaluationValidationIssue(
                    severity: .warning,
                    code: "empty_results",
                    message: "The artifact contains no sample rows."
                )
            )
        }
        if summaries.isEmpty {
            issues.append(
                EvaluationValidationIssue(
                    severity: .warning,
                    code: "empty_summary",
                    message: "The artifact contains no aggregate summary metrics."
                )
            )
        }
        return issues
    }

    private var metricValidationIssues: [EvaluationValidationIssue] {
        var issues: [EvaluationValidationIssue] = []
        let supportedKinds = Set(["pass", "fail", "score", "ignore"])
        for sample in samples {
            for metric in sample.metrics {
                if let kind = metric.kind, !supportedKinds.contains(kind) {
                    issues.append(
                        EvaluationValidationIssue(
                            severity: .warning,
                            code: "unknown_metric_kind",
                            message: "Metric '\(metric.name)' uses unknown kind '\(kind)'.",
                            sampleIndex: sample.index,
                            metric: metric.name
                        )
                    )
                }
            }
        }
        return issues
    }
}

extension EvaluationSample {
    public var prompt: String? {
        input?["input"]?["prompt"]?.stringValue
            ?? input?["record"]?["prompt"]?.stringValue
            ?? input?["prompt"]?.stringValue
            ?? input?["promptDescription"]?.stringValue
    }

    public func hasFailure(
        includingStructuralDifferences: Bool
    ) -> Bool {
        hasFailure || (includingStructuralDifferences && !subjectExpectedDifferences.isEmpty)
    }

    public func stableKey(
        using strategy: EvaluationSampleKeyStrategy
    ) -> EvaluationSampleKey? {
        switch strategy {
        case .jsonPointer(let pointer):
            guard let value = input?.value(atJSONPointer: pointer) else {
                return nil
            }
            return EvaluationSampleKey(
                strategy: strategy,
                value: value.canonicalJSONString
            )
        case .canonicalInputDigest:
            guard
                let input,
                let data = try? input.encodedData()
            else {
                return nil
            }
            let digest = SHA256.hash(data: data).map {
                String(format: "%02x", $0)
            }.joined()
            return EvaluationSampleKey(
                strategy: strategy,
                value: digest
            )
        }
    }

    public var responseValue: JSONValue? {
        (response?["value"] ?? response).map(normalizeStructuredJSONString)
    }

    public var expectedValue: JSONValue? {
        expected.map(normalizeStructuredJSONString)
    }

    public var responseText: String? {
        guard let rawResponseValue = response?["value"] ?? response else {
            return nil
        }
        if let value = rawResponseValue.stringValue {
            return value
        }
        guard let data = try? rawResponseValue.encodedData() else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public var subjectExpectedDifferences: [EvaluationValueDifference] {
        guard
            let responseValue,
            let expectedValue,
            expectedValue != .null
        else {
            return []
        }
        return valueDifferences(
            subject: responseValue,
            expected: expectedValue,
            path: "$"
        )
    }
}

public enum EvaluationSampleKeyStrategy:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    case jsonPointer(String)
    case canonicalInputDigest
}

public struct EvaluationSampleKey:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let strategy: EvaluationSampleKeyStrategy
    public let value: String

    public init(
        strategy: EvaluationSampleKeyStrategy,
        value: String
    ) {
        self.strategy = strategy
        self.value = value
    }
}

public enum EvaluationValueDifferenceKind: String, Codable, Sendable {
    case typeMismatch = "type-mismatch"
    case valueMismatch = "value-mismatch"
    case arrayCountMismatch = "array-count-mismatch"
    case missingFromSubject = "missing-from-subject"
    case unexpectedInSubject = "unexpected-in-subject"
}

public struct EvaluationValueDifference: Codable, Equatable, Sendable {
    public let path: String
    public let kind: EvaluationValueDifferenceKind
    public let message: String
    public let subject: JSONValue?
    public let expected: JSONValue?
}

private func median(of values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    if sorted.count.isMultiple(of: 2) {
        return (sorted[middle - 1] + sorted[middle]) / 2
    }
    return sorted[middle]
}

private func normalizeStructuredJSONString(_ value: JSONValue) -> JSONValue {
    guard
        let string = value.stringValue,
        let decoded = JSONValue.decodeJSONString(string),
        decoded.objectValue != nil || decoded.arrayValue != nil
    else {
        return value
    }
    return decoded
}

extension JSONValue {
    public func value(atJSONPointer pointer: String) -> JSONValue? {
        guard !pointer.isEmpty else { return self }
        guard pointer.first == "/" else { return nil }

        let tokens = pointer.dropFirst().split(
            separator: "/",
            omittingEmptySubsequences: false
        )
        var value = self
        for rawToken in tokens {
            guard let token = decodeJSONPointerToken(String(rawToken)) else {
                return nil
            }
            switch value {
            case .object(let object):
                guard let child = object[token] else { return nil }
                value = child
            case .array(let array):
                guard
                    token != "-",
                    let index = Int(token),
                    index >= 0,
                    index < array.count
                else {
                    return nil
                }
                value = array[index]
            default:
                return nil
            }
        }
        return value
    }

    public var canonicalJSONString: String {
        guard
            let data = try? encodedData(),
            let value = String(data: data, encoding: .utf8)
        else {
            return "null"
        }
        return value
    }
}

private func decodeJSONPointerToken(_ token: String) -> String? {
    var decoded = ""
    var index = token.startIndex
    while index < token.endIndex {
        guard token[index] == "~" else {
            decoded.append(token[index])
            index = token.index(after: index)
            continue
        }

        let escapedIndex = token.index(after: index)
        guard escapedIndex < token.endIndex else { return nil }
        switch token[escapedIndex] {
        case "0":
            decoded.append("~")
        case "1":
            decoded.append("/")
        default:
            return nil
        }
        index = token.index(after: escapedIndex)
    }
    return decoded
}

private func valueDifferences(
    subject: JSONValue,
    expected: JSONValue,
    path: String
) -> [EvaluationValueDifference] {
    switch (subject, expected) {
    case (.null, .null):
        return []
    case (.bool(let subject), .bool(let expected)):
        return scalarDifference(
            subject: .bool(subject),
            expected: .bool(expected),
            path: path,
            equal: subject == expected
        )
    case (.integer, .integer), (.unsignedInteger, .unsignedInteger), (.number, .number):
        return scalarDifference(
            subject: subject,
            expected: expected,
            path: path,
            equal: subject == expected
        )
    case (.integer(let signed), .unsignedInteger(let unsigned)),
        (.unsignedInteger(let unsigned), .integer(let signed)):
        return scalarDifference(
            subject: subject,
            expected: expected,
            path: path,
            equal: UInt64(exactly: signed) == unsigned
        )
    case (.number(let number), .unsignedInteger(let unsigned)),
        (.unsignedInteger(let unsigned), .number(let number)):
        return scalarDifference(
            subject: subject,
            expected: expected,
            path: path,
            equal: UInt64(exactly: number) == unsigned
        )
    case (.integer(let subject), .number(let expected)):
        return scalarDifference(
            subject: .integer(subject),
            expected: .number(expected),
            path: path,
            equal: Double(subject) == expected
        )
    case (.number(let subject), .integer(let expected)):
        return scalarDifference(
            subject: .number(subject),
            expected: .integer(expected),
            path: path,
            equal: subject == Double(expected)
        )
    case (.string(let subject), .string(let expected)):
        return scalarDifference(
            subject: .string(subject),
            expected: .string(expected),
            path: path,
            equal: subject == expected
        )
    case (.array(let subject), .array(let expected)):
        var differences: [EvaluationValueDifference] = []
        if subject.count != expected.count {
            differences.append(
                EvaluationValueDifference(
                    path: path,
                    kind: .arrayCountMismatch,
                    message: """
                        Subject has \(subject.count) item(s); expected has \
                        \(expected.count).
                        """,
                    subject: .integer(Int64(subject.count)),
                    expected: .integer(Int64(expected.count))
                )
            )
        }
        for index in 0..<min(subject.count, expected.count) {
            differences.append(
                contentsOf: valueDifferences(
                    subject: subject[index],
                    expected: expected[index],
                    path: "\(path)[\(index)]"
                )
            )
        }
        if subject.count < expected.count {
            for index in subject.count..<expected.count {
                differences.append(
                    EvaluationValueDifference(
                        path: "\(path)[\(index)]",
                        kind: .missingFromSubject,
                        message: "Expected array item is missing from the subject.",
                        subject: nil,
                        expected: expected[index]
                    )
                )
            }
        }
        if expected.count < subject.count {
            for index in expected.count..<subject.count {
                differences.append(
                    EvaluationValueDifference(
                        path: "\(path)[\(index)]",
                        kind: .unexpectedInSubject,
                        message: "Subject contains an unexpected array item.",
                        subject: subject[index],
                        expected: nil
                    )
                )
            }
        }
        return differences
    case (.object(let subject), .object(let expected)):
        var differences: [EvaluationValueDifference] = []
        for key in expected.keys.sorted() {
            let childPath = jsonPath(path, key: key)
            guard let subjectValue = subject[key] else {
                differences.append(
                    EvaluationValueDifference(
                        path: childPath,
                        kind: .missingFromSubject,
                        message: "Expected key is missing from the subject.",
                        subject: nil,
                        expected: expected[key]
                    )
                )
                continue
            }
            differences.append(
                contentsOf: valueDifferences(
                    subject: subjectValue,
                    expected: expected[key] ?? .null,
                    path: childPath
                )
            )
        }
        for key in subject.keys.sorted() where expected[key] == nil {
            differences.append(
                EvaluationValueDifference(
                    path: jsonPath(path, key: key),
                    kind: .unexpectedInSubject,
                    message: "Subject contains an unexpected key.",
                    subject: subject[key],
                    expected: nil
                )
            )
        }
        return differences
    default:
        return [
            EvaluationValueDifference(
                path: path,
                kind: .typeMismatch,
                message: "Subject and expected values use different JSON types.",
                subject: subject,
                expected: expected
            )
        ]
    }
}

private func scalarDifference(
    subject: JSONValue,
    expected: JSONValue,
    path: String,
    equal: Bool
) -> [EvaluationValueDifference] {
    guard !equal else { return [] }
    return [
        EvaluationValueDifference(
            path: path,
            kind: .valueMismatch,
            message: "Subject and expected values do not match.",
            subject: subject,
            expected: expected
        )
    ]
}

private func jsonPath(_ parent: String, key: String) -> String {
    let identifier = key.unicodeScalars.allSatisfy {
        CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "_")
        ).contains($0)
    }
    if identifier,
        key.unicodeScalars.first.map({
            CharacterSet.letters.union(
                CharacterSet(charactersIn: "_")
            ).contains($0)
        }) == true
    {
        return "\(parent).\(key)"
    }
    let escaped =
        key
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    return "\(parent)[\"\(escaped)\"]"
}

public struct EvaluationGateRule: Codable, Equatable, Sendable {
    public enum Comparison: String, Codable, Sendable {
        case greaterThan = ">"
        case greaterThanOrEqual = ">="
        case lessThan = "<"
        case lessThanOrEqual = "<="
        case equal = "=="
        case notEqual = "!="
    }

    /// Tolerance applied to `==` and `!=` rules so floating-point rounding
    /// noise does not flip a gate. Two values are treated as equal when they
    /// differ by no more than `equalityTolerance` scaled by
    /// `max(1, |actual|, |expected|)`.
    public static let equalityTolerance = 1e-9

    public let expression: String
    public let metric: String
    public let comparison: Comparison
    public let expected: Double

    /// Returns true when the two values are equal within
    /// ``equalityTolerance`` scaled by `max(1, |lhs|, |rhs|)`.
    public static func approximatelyEqual(
        _ lhs: Double,
        _ rhs: Double
    ) -> Bool {
        lhs == rhs
            || abs(lhs - rhs) <= equalityTolerance * max(1, abs(lhs), abs(rhs))
    }

    public init(_ expression: String) throws {
        let pattern = #"^\s*(.+?)\s*(>=|<=|==|!=|>|<)\s*(-?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)\s*$"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(expression.startIndex..., in: expression)
        guard
            let match = regex.firstMatch(in: expression, range: range),
            match.numberOfRanges == 4,
            let metricRange = Range(match.range(at: 1), in: expression),
            let comparisonRange = Range(match.range(at: 2), in: expression),
            let valueRange = Range(match.range(at: 3), in: expression),
            let comparison = Comparison(
                rawValue: String(expression[comparisonRange])
            ),
            let expected = Double(expression[valueRange])
        else {
            throw EvaluationGateError.invalidRule(expression)
        }

        self.expression = expression
        metric = String(expression[metricRange])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.comparison = comparison
        self.expected = expected
    }

    public func evaluate(
        in artifact: EvaluationArtifact
    ) throws -> EvaluationGateResult {
        let match = try artifact.gateMetric(named: metric)
        guard let actual = match.value else {
            throw EvaluationGateError.nonNumericMetric(match.name)
        }
        let passed: Bool
        switch comparison {
        case .greaterThan:
            passed = actual > expected
        case .greaterThanOrEqual:
            passed = actual >= expected
        case .lessThan:
            passed = actual < expected
        case .lessThanOrEqual:
            passed = actual <= expected
        case .equal:
            passed = Self.approximatelyEqual(actual, expected)
        case .notEqual:
            passed = !Self.approximatelyEqual(actual, expected)
        }
        return EvaluationGateResult(
            expression: expression,
            resolvedMetric: match.name,
            actual: actual,
            expected: expected,
            comparison: comparison,
            passed: passed
        )
    }
}

public struct EvaluationGateResult: Codable, Equatable, Sendable {
    public let expression: String
    public let resolvedMetric: String
    public let actual: Double
    public let expected: Double
    public let comparison: EvaluationGateRule.Comparison
    public let passed: Bool
}

extension EvaluationSummaryMetric {
    fileprivate func isSameAggregate(as other: Self) -> Bool {
        group == other.group
            && sourceMetric == other.sourceMetric
            && operationType == other.operationType
    }
}

private struct GateCandidate {
    let metric: EvaluationSummaryMetric
    /// The aggregate's name without the suffix that keeps saved names unique.
    let label: String

    var qualifiedLabel: String {
        metric.group.map { "\($0)/\(label)" } ?? label
    }

    var qualifiedSource: String? {
        guard let group = metric.group, let source = metric.sourceMetric else {
            return nil
        }
        return "\(group)/\(source)"
    }
}

extension EvaluationArtifact {
    /// Finds the one aggregate that a gate rule names.
    ///
    /// Groups can repeat an aggregate. The framework then saves the first as
    /// "Mean of Accuracy" and the next as "Mean of Accuracy.1", so a plain name
    /// is accepted only when it cannot mean another group's value.
    func gateMetric(named requested: String) throws -> EvaluationSummaryMetric {
        let candidates = gateCandidates
        let matches = gateMatches(named: requested, in: candidates)
        guard let match = matches.first else {
            throw EvaluationGateError.metricNotFound(requested)
        }
        guard matches.count == 1 else {
            throw EvaluationGateError.ambiguousMetric(
                requested,
                gateNames(for: matches, in: candidates)
            )
        }
        return match.metric
    }

    /// Finds the same aggregate in the baseline and in this candidate.
    ///
    /// Each file numbers its repeated names on its own, so "Mean of Accuracy.1"
    /// can be another group in each of them.
    func gateMetrics(
        named requested: String,
        baseline: EvaluationArtifact
    ) throws -> (baseline: EvaluationSummaryMetric, candidate: EvaluationSummaryMetric) {
        let ours = try gateMetric(named: requested)
        let theirs = try baseline.gateMetric(named: requested)
        guard ours.isSameAggregate(as: theirs) else {
            let candidates = gateCandidates
            let baselineCandidates = baseline.gateCandidates
            let matches = candidates.filter {
                $0.metric.isSameAggregate(as: ours) || $0.metric.isSameAggregate(as: theirs)
            }
            throw EvaluationGateError.ambiguousMetric(
                requested,
                gateNames(for: matches, in: candidates).filter { name in
                    let ours = gateMatches(named: name, in: candidates)
                    let theirs = baseline.gateMatches(named: name, in: baselineCandidates)
                    return theirs.count == 1
                        && theirs[0].metric.isSameAggregate(as: ours[0].metric)
                }
            )
        }
        return (theirs, ours)
    }

    private var gateCandidates: [GateCandidate] {
        let summaries = summaries
        return summaries.map { metric in
            GateCandidate(metric: metric, label: label(of: metric, in: summaries))
        }
    }

    private func gateMatches(
        named requested: String,
        in candidates: [GateCandidate]
    ) -> [GateCandidate] {
        let labelled = candidates.filter { $0.label == requested }
        let ungrouped = labelled.filter { $0.metric.group == nil }
        return [
            candidates.filter { $0.metric.name == requested && $0.label != requested },
            ungrouped.count == 1 ? ungrouped : labelled,
            candidates.filter { $0.qualifiedLabel == requested },
            candidates.filter { $0.metric.sourceMetric == requested },
            candidates.filter { $0.qualifiedSource == requested }
        ].first { !$0.isEmpty } ?? []
    }

    /// Names that a rule can use to select each match on its own.
    private func gateNames(
        for matches: [GateCandidate],
        in candidates: [GateCandidate]
    ) -> [String] {
        matches.compactMap { match in
            [match.qualifiedLabel, match.metric.name].first { name in
                let found = gateMatches(named: name, in: candidates)
                return found.count == 1 && found[0].metric == match.metric
            }
        }
    }

    private func label(
        of metric: EvaluationSummaryMetric,
        in summaries: [EvaluationSummaryMetric]
    ) -> String {
        // A custom aggregate stores its own label.
        if let label = metric.details["operation"]?["label"]?.stringValue,
            metric.name == label
                || metric.name.hasPrefix(label + ".")
                    && metric.name.dropFirst(label.count).wholeMatch(of: /\.[0-9]+/) != nil
        {
            return label
        }
        guard metric.operationType != nil,
            let suffix = metric.name.firstRange(of: /\.[0-9]+$/)
        else {
            return metric.name
        }
        let label = String(metric.name[..<suffix.lowerBound])
        let repeats = summaries.contains {
            $0.name == label
                && $0.sourceMetric == metric.sourceMetric
                && $0.operationType == metric.operationType
        }
        return repeats ? label : metric.name
    }
}

public enum EvaluationGateError: LocalizedError {
    case invalidRule(String)
    case metricNotFound(String)
    case ambiguousMetric(String, [String])
    case nonNumericMetric(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRule(let rule):
            """
            Invalid gate rule '\(rule)'. Use an explicit expression such as \
            'Mean of Accuracy>=0.9'.
            """
        case .metricNotFound(let metric):
            "No aggregate metric matches '\(metric)'."
        case .ambiguousMetric(let metric, let matches):
            if matches.isEmpty {
                """
                Metric '\(metric)' does not identify one aggregate. Give each \
                aggregate a different name or group.
                """
            } else {
                """
                Metric '\(metric)' is ambiguous. Use one of: \
                \(matches.map { "'\($0)'" }.joined(separator: ", ")).
                """
            }
        case .nonNumericMetric(let metric):
            "Aggregate metric '\(metric)' does not have a numeric value."
        }
    }
}
