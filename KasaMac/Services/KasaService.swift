//
//  KasaService.swift
//  KasaMac
//

import Foundation

struct KasaCredentials: Sendable {
    var username: String
    var password: String

    var isPopulated: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }
}

enum KasaServiceError: LocalizedError {
    case scriptNotFound
    case pythonNotFound
    case missingDependency(String)
    case processTimedOut(TimeInterval)
    case commandFailed(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .scriptNotFound:
            return "Could not find kasa_cli.py in the app bundle."
        case .pythonNotFound:
            return "Could not find a Python 3 interpreter. Run ./scripts/setup_python.sh or set a custom Python path in Settings."
        case .missingDependency(let message):
            return message
        case .processTimedOut(let seconds):
            return "Kasa request timed out after \(Int(seconds))s."
        case .commandFailed(let message):
            return message
        case .invalidResponse(let detail):
            return "Unexpected response from kasa_cli.py: \(detail)"
        }
    }
}

private struct DiscoverResponse: Decodable {
    let ok: Bool
    let plugs: [KasaPlug]?
    let error: String?
    let code: String?
}

private struct SinglePlugResponse: Decodable {
    let ok: Bool
    let plug: KasaPlug?
    let error: String?
    let code: String?
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// Runs the bundled `kasa_cli.py` helper asynchronously via `Process`.
struct KasaService: Sendable {
    struct Configuration: Sendable {
        var customPythonPath: String = ""
        var credentials: KasaCredentials = KasaCredentials(username: "", password: "")
        var broadcastTarget: String = ""
    }

    func discover(
        timeout: Int = 4,
        configuration: Configuration
    ) async throws -> [KasaPlug] {
        var args = ["discover", "--timeout", String(timeout)]
        let trimmedTarget = configuration.broadcastTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTarget.isEmpty {
            args.append(contentsOf: ["--target", trimmedTarget])
        }

        let data = try await runCLI(
            arguments: args,
            timeoutSeconds: TimeInterval(timeout + 8),
            configuration: configuration
        )

        let decoded = try decode(DiscoverResponse.self, from: data)
        guard decoded.ok, let plugs = decoded.plugs else {
            throw mapError(code: decoded.code, message: decoded.error)
        }
        return plugs
    }

    func setState(
        host: String,
        childIndex: Int?,
        isOn: Bool,
        timeout: Int = 5,
        configuration: Configuration
    ) async throws -> KasaPlug {
        var args = [
            "set",
            "--host", host,
            "--state", isOn ? "on" : "off",
            "--timeout", String(timeout),
        ]
        if let childIndex {
            args.append(contentsOf: ["--child-index", String(childIndex)])
        }

        let data = try await runCLI(
            arguments: args,
            timeoutSeconds: TimeInterval(timeout + 8),
            configuration: configuration
        )

        let decoded = try decode(SinglePlugResponse.self, from: data)
        guard decoded.ok, let plug = decoded.plug else {
            throw mapError(code: decoded.code, message: decoded.error)
        }
        return plug
    }

    func resolvedPythonPath(customPath: String) -> String? {
        let fileManager = FileManager.default
        let trimmedCustom = customPath.trimmingCharacters(in: .whitespacesAndNewlines)

        var candidates: [String] = []
        if !trimmedCustom.isEmpty {
            let expanded = (trimmedCustom as NSString).expandingTildeInPath
            candidates.append(expanded)
        }

        if let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(appSupport.appendingPathComponent("KasaMac/venv/bin/python3").path)
        }

        if let repoRoot = Self.sourceRepoRoot() {
            candidates.append(repoRoot.appendingPathComponent(".venv/bin/python3").path)
            candidates.append(repoRoot.appendingPathComponent("venv/bin/python3").path)
            candidates.append(repoRoot.appendingPathComponent("KasaMac/proj_venv/bin/python3").path)
        }

        candidates.append(contentsOf: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ])

        return candidates.first { fileManager.isExecutableFile(atPath: $0) }
    }

    // MARK: - Private

    private func resolveScriptURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "kasa_cli", withExtension: "py") {
            return bundled
        }

        // Fallback when running outside a full bundle (e.g. previews or tests)
        if let repoRoot = Self.sourceRepoRoot() {
            let fallback = repoRoot.appendingPathComponent("KasaMac/Python Files/kasa_cli.py")
            if FileManager.default.fileExists(atPath: fallback.path) {
                return fallback
            }
        }
        return nil
    }

    private static func sourceRepoRoot() -> URL? {
        // KasaMac/Services/KasaService.swift -> up 3 levels to repo root
        let fileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = fileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: repoRoot.path) ? repoRoot : nil
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "<binary>"
            throw KasaServiceError.invalidResponse(raw.isEmpty ? error.localizedDescription : raw)
        }
    }

    private func mapError(code: String?, message: String?) -> KasaServiceError {
        let msg = message ?? "Unknown error communicating with Kasa device."
        if code == "missing_dependency" {
            return .missingDependency(msg)
        }
        return .commandFailed(msg)
    }

    private func runCLI(
        arguments: [String],
        timeoutSeconds: TimeInterval,
        configuration: Configuration
    ) async throws -> Data {
        guard let scriptURL = resolveScriptURL() else {
            throw KasaServiceError.scriptNotFound
        }
        guard let pythonPath = resolvedPythonPath(customPath: configuration.customPythonPath) else {
            throw KasaServiceError.pythonNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: pythonPath)
                process.arguments = [scriptURL.path] + arguments

                var env = ProcessInfo.processInfo.environment
                env["PYTHONUNBUFFERED"] = "1"
                if configuration.credentials.isPopulated {
                    env["KASA_USERNAME"] = configuration.credentials.username.trimmingCharacters(in: .whitespacesAndNewlines)
                    env["KASA_PASSWORD"] = configuration.credentials.password
                } else {
                    env.removeValue(forKey: "KASA_USERNAME")
                    env.removeValue(forKey: "KASA_PASSWORD")
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: KasaServiceError.commandFailed(error.localizedDescription))
                    return
                }

                let timedOut = LockedFlag()
                let timeoutWorkItem = DispatchWorkItem {
                    if process.isRunning {
                        timedOut.set()
                        process.terminate()
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + timeoutSeconds,
                    execute: timeoutWorkItem
                )

                final class DataBox: @unchecked Sendable {
                    private let lock = NSLock()
                    private var data = Data()
                    func set(_ newData: Data) {
                        lock.lock()
                        data = newData
                        lock.unlock()
                    }
                    func get() -> Data {
                        lock.lock()
                        defer { lock.unlock() }
                        return data
                    }
                }

                let stderrBox = DataBox()
                let stderrGroup = DispatchGroup()
                stderrGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    stderrGroup.leave()
                }

                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stderrGroup.wait()
                timeoutWorkItem.cancel()

                if timedOut.get() {
                    continuation.resume(throwing: KasaServiceError.processTimedOut(timeoutSeconds))
                    return
                }

                // kasa_cli.py always writes structured JSON to stdout, even on errors.
                if !stdoutData.isEmpty {
                    continuation.resume(returning: stdoutData)
                    return
                }

                let stderrText = String(data: stderrBox.get(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let fallbackMsg = stderrText.isEmpty
                    ? "Python exited with status \(process.terminationStatus)."
                    : stderrText
                continuation.resume(throwing: KasaServiceError.commandFailed(fallbackMsg))
            }
        }
    }
}
