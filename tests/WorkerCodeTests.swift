// The codes the Python sign-in modules send and the Swift types that read them are the same sets. A code
// only one side knows would reach the person as an unrecognized failure, or never be sent.
import Foundation
import Testing
@testable import KVPNCore

struct WorkerCodeTests {
    /// The three code sets as the Python modules declare them, printed by Python itself.
    private static func pythonSets() throws -> [String: Set<String>] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let script = """
        import json, sys
        sys.path.insert(0, sys.argv[1])
        import auth_worker, kvpn_gateway, kvpn_sms
        print(json.dumps({"steps": kvpn_gateway.GATEWAY_STEPS, "reasons": kvpn_sms.REASONS,
                          "kinds": auth_worker.ERROR_KINDS, "deliveries": auth_worker.DELIVERIES}))
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", "-c", script, root.appendingPathComponent("signin").path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let decoded = try JSONDecoder().decode([String: [String]].self, from: data)
        return decoded.mapValues(Set.init)
    }

    @Test func pythonAndSwiftShareEveryWorkerCode() throws {
        let python = try Self.pythonSets()
        let steps = Set(GatewayStep.allCases.filter { $0 != .unrecognized }.map(\.rawValue))
        #expect(python["steps"] == steps)
        #expect(python["reasons"] == Set(SMSReason.allCases.map(\.rawValue)))
        #expect(python["kinds"] == Set(WorkerErrorKind.allCases.map(\.rawValue)))
        #expect(python["deliveries"] == Set(CodeDelivery.allCases.map(\.rawValue)))
    }
}
