import Foundation
import XCEvalFormat

public struct XcodeEvaluationExport: Sendable {
    public let outputDirectory: URL
    public let files: [URL]
    public let manifest: JSONValue?

    /// Moves the export to a path where nothing exists yet.
    package func moved(to destination: URL) throws -> XcodeEvaluationExport {
        try FileManager.default.moveItem(at: outputDirectory, to: destination)
        return try relocated(to: destination)
    }

    /// Describes the same export after its directory has moved.
    package func relocated(to destination: URL) throws -> XcodeEvaluationExport {
        XcodeEvaluationExport(
            outputDirectory: destination,
            files: try EvaluationArtifactLoader.artifactFiles(
                in: destination,
                includingJSONLines: false
            ),
            manifest: manifest
        )
    }
}

public enum XcodeEvaluationExporter {
    public static func export(
        xcresult: URL,
        outputDirectory: URL,
        installation: XcodeInstallation,
        testID: String? = nil,
        onlyFailures: Bool = false
    ) throws -> XcodeEvaluationExport {
        var arguments = [
            "xcresulttool",
            "export",
            "evaluations",
            "--path",
            xcresult.path,
            "--output-path",
            outputDirectory.path
        ]
        if onlyFailures {
            arguments.append("--only-failures")
        }
        if let testID {
            arguments.append(contentsOf: ["--test-id", testID])
        }

        let result = try ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: arguments,
            environment: XcodeLocator.environment(for: installation),
            options: ProcessExecutionOptions(handlesInterruptSignals: true)
        )
        guard result.terminationReason != .cancelled else {
            throw ExportCancelledError()
        }
        guard result.status == 0 else {
            throw XcodeEvaluationExportError.processFailed(
                status: result.status,
                message: result.standardErrorString
            )
        }

        let manifestURL = outputDirectory.appendingPathComponent("manifest.json")
        let manifest = try? JSONValue.decode(Data(contentsOf: manifestURL))
        let files = try EvaluationArtifactLoader.artifactFiles(
            in: outputDirectory,
            includingJSONLines: false
        )
        return XcodeEvaluationExport(
            outputDirectory: outputDirectory,
            files: files,
            manifest: manifest
        )
    }
}

private struct ExportCancelledError: LocalizedError {
    var errorDescription: String? { "The export was cancelled." }
}

public enum XcodeEvaluationExportError: LocalizedError {
    case processFailed(status: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .processFailed(let status, let message):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "'xcresulttool export evaluations' failed with exit status \(status)."
            }
            return """
                'xcresulttool export evaluations' failed with exit status \
                \(status): \(detail)
                """
        }
    }
}
