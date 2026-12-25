import Foundation
import Observation

public enum InstanceRunState: Sendable, Equatable {
    case idle
    case preparing(stage: String, progress: Double)
    case running(pid: Int32, startedAt: Date)
    case crashed(exitCode: Int32)
}

@MainActor
@Observable
public final class InstanceRunSession: Identifiable {
    public let id: String // instance ID
    public var state: InstanceRunState = .idle
    public var logs: [LogEntry] = []
    public var lastSession: AuthSession?
    fileprivate var process: Process?
    fileprivate var task: Task<Void, Never>?

    private let maxLogEntries = 20_000

    public init(instanceID: String) {
        self.id = instanceID
    }

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    public var isBusy: Bool {
        switch state {
        case .preparing, .running: return true
        default: return false
        }
    }

    public func appendLog(_ entry: LogEntry) {
        logs.append(entry)
        if logs.count > maxLogEntries {
            logs.removeFirst(logs.count - maxLogEntries)
        }
    }

    public func appendLogs(_ entries: [LogEntry]) {
        guard !entries.isEmpty else { return }
        logs.append(contentsOf: entries)
        if logs.count > maxLogEntries {
            logs.removeFirst(logs.count - maxLogEntries)
        }
    }

    public func clearLogs() {
        logs.removeAll()
    }

    public var fullLogText: String {
        logs.map(\.formattedLine).joined(separator: "\n")
    }
}

public enum LaunchError: Error, LocalizedError, Sendable {
    case missingJar(String)
    case noJavaFound
    case noAccountAvailable
    case profileMissingMainClass
    case processFailedToStart(String)

    public var errorDescription: String? {
        switch self {
        case .missingJar(let name): return "Launcher helper \(name) could not be found. Rebuild JARs."
        case .noJavaFound: return "No compatible Java installation was found on this Mac."
        case .noAccountAvailable: return "Please add a Microsoft or Offline account before launching."
        case .profileMissingMainClass: return "Launch profile does not specify a main class."
        case .processFailedToStart(let msg): return "Could not start Minecraft process: \(msg)"
        }
    }
}

@MainActor
@Observable
public final class LaunchCoordinator {
    public let paths: PrismPaths
    public let metaClient: MetaClient
    public let authEngine: AuthEngine
    public let downloadManager: DownloadManager

    public private(set) var sessions: [String: InstanceRunSession] = [:]

    public init(
        paths: PrismPaths,
        metaClient: MetaClient? = nil,
        authEngine: AuthEngine = AuthEngine(),
        downloadManager: DownloadManager = DownloadManager()
    ) {
        self.paths = paths
        self.metaClient = metaClient ?? MetaClient(paths: paths)
        self.authEngine = authEngine
        self.downloadManager = downloadManager
    }

    public func session(for instanceID: String) -> InstanceRunSession {
        if let existing = sessions[instanceID] {
            return existing
        }
        let created = InstanceRunSession(instanceID: instanceID)
        sessions[instanceID] = created
        return created
    }

    public var runningInstanceIDs: [String] {
        sessions.values.filter(\.isRunning).map(\.id)
    }

    public var activePreparingSessions: [InstanceRunSession] {
        sessions.values.filter {
            if case .preparing = $0.state { return true }
            return false
        }
    }

    public func launch(
        instance: MinecraftInstance,
        mode: LaunchMode = .normal,
        account: MinecraftAccount?,
        offlineName: String? = nil,
        target: MinecraftTarget? = nil,
        settings: AppSettings,
        accountStore: AccountStore,
        instanceStore: InstanceStore
    ) {
        let runSession = session(for: instance.id)
        guard !runSession.isBusy else { return }

        runSession.clearLogs()
        runSession.state = .preparing(stage: "Preparing launch…", progress: 0.05)

        runSession.task = Task {
            do {
                try await executeLaunch(
                    instance: instance,
                    mode: mode,
                    account: account,
                    offlineName: offlineName,
                    target: target,
                    settings: settings,
                    accountStore: accountStore,
                    instanceStore: instanceStore,
                    runSession: runSession
                )
            } catch is CancellationError {
                runSession.appendLog(LogEntry(level: .launcher, message: "Launch cancelled by user."))
                runSession.state = .idle
            } catch {
                runSession.appendLog(LogEntry(level: .fatal, message: "Launch failed: \(error.localizedDescription)"))
                runSession.state = .crashed(exitCode: -1)
            }
        }
    }

    public func kill(instanceID: String) {
        guard let runSession = sessions[instanceID] else { return }
        runSession.task?.cancel()
        if let proc = runSession.process, proc.isRunning {
            proc.terminate()
            runSession.appendLog(LogEntry(level: .launcher, message: "Process terminated by user."))
        }
        runSession.process = nil
        runSession.state = .idle
    }

    private func executeLaunch(
        instance: MinecraftInstance,
        mode: LaunchMode,
        account: MinecraftAccount?,
        offlineName: String?,
        target: MinecraftTarget?,
        settings: AppSettings,
        accountStore: AccountStore,
        instanceStore: InstanceStore,
        runSession: InstanceRunSession
    ) async throws {
        // 1. Account & Auth Refresh
        guard var resolvedAccount = account ?? accountStore.defaultAccount else {
            throw LaunchError.noAccountAvailable
        }
        if mode != .offline && resolvedAccount.type == .msa && resolvedAccount.ygg?.isExpired == true {
            runSession.state = .preparing(stage: "Refreshing Microsoft account…", progress: 0.1)
            runSession.appendLog(LogEntry(level: .launcher, message: "Refreshing Microsoft session for \(resolvedAccount.profileName)…"))
            resolvedAccount = try await authEngine.refreshAccount(
                resolvedAccount,
                fallbackClientID: settings.effectiveMSAClientID
            )
            try? accountStore.upsertAccount(resolvedAccount, makeDefaultIfEmpty: false)
        }

        let authSession = resolvedAccount.makeAuthSession(launchMode: mode, offlineNameOverride: offlineName)
        runSession.lastSession = authSession
        let censor = LogCensor(session: authSession)

        // 2. Ensure game folders exist
        try FileManager.default.createDirectory(at: instance.gameRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: instance.gameRoot.appendingPathComponent("server-resource-packs", isDirectory: true),
            withIntermediateDirectories: true
        )

        runSession.appendLog(LogEntry(level: .launcher, message: "Prism Launcher \(PrismBuildInfo.version) (Native SwiftUI macOS)"))
        runSession.appendLog(LogEntry(level: .launcher, message: "Minecraft folder: \(instance.gameRoot.path)"))

        // 3. Resolve metadata & launch profile
        runSession.state = .preparing(stage: "Resolving Minecraft metadata…", progress: 0.2)
        let profile = try await metaClient.resolveLaunchProfile(
            for: instance,
            context: RuntimeContext(),
            offline: mode == .offline
        )
        guard !profile.mainClass.isEmpty else {
            throw LaunchError.profileMissingMainClass
        }

        // 4. Locate Java
        runSession.state = .preparing(stage: "Checking Java runtime…", progress: 0.3)
        let selectedJava = try await resolveJava(for: instance, profile: profile, settings: settings)
        runSession.appendLog(LogEntry(
            level: .launcher,
            message: "Java: \(selectedJava.version.rawString) (\(selectedJava.vendor), \(selectedJava.normalizedArch)) at \(selectedJava.path)"
        ))

        // 5. Download libraries & assets (when online)
        if mode != .offline {
            runSession.state = .preparing(stage: "Downloading libraries…", progress: 0.45)
            var libItems: [DownloadTaskItem] = []
            if let mainJar = profile.mainJar {
                libItems.append(DownloadTaskItem(
                    url: mainJar.url,
                    destination: paths.librariesDir.appendingPathComponent(mainJar.relativePath),
                    sha1: mainJar.sha1,
                    expectedSize: mainJar.size
                ))
            }
            for lib in profile.libraries + profile.natives {
                libItems.append(DownloadTaskItem(
                    url: lib.url,
                    destination: paths.librariesDir.appendingPathComponent(lib.relativePath),
                    sha1: lib.sha1,
                    expectedSize: lib.size
                ))
            }
            try await downloadManager.downloadAll(libItems, maxConcurrent: settings.concurrentDownloads) { done, total, name in
                let fraction = 0.45 + 0.25 * (Double(done) / Double(max(1, total)))
                Task { @MainActor in
                    runSession.state = .preparing(stage: "Libraries (\(done)/\(total)): \(name)", progress: fraction)
                }
            }

            runSession.state = .preparing(stage: "Downloading Minecraft assets…", progress: 0.72)
            try await AssetDownloader.downloadAssets(
                profile: profile,
                paths: paths,
                downloader: downloadManager,
                maxConcurrent: settings.concurrentDownloads
            ) { done, total, _ in
                let fraction = 0.72 + 0.18 * (Double(done) / Double(max(1, total)))
                Task { @MainActor in
                    runSession.state = .preparing(stage: "Assets (\(done)/\(total))", progress: fraction)
                }
            }
        }

        // 6. Extract natives
        runSession.state = .preparing(stage: "Extracting macOS natives…", progress: 0.92)
        try NativeExtractor.extractNatives(profile: profile, paths: paths, destinationDir: instance.nativesDir)

        // 7. Locate helper JARs
        guard let newLaunchJar = paths.jarURL(named: "NewLaunch.jar") else {
            throw LaunchError.missingJar("NewLaunch.jar")
        }
        let legacyJar = profile.isLegacy ? paths.jarURL(named: "NewLaunchLegacy.jar") : nil

        let launchConfig = LaunchConfiguration.resolve(for: instance, settings: settings, java: selectedJava)
        let jvmArgs = LaunchScriptBuilder.buildJVMArguments(
            instance: instance,
            profile: profile,
            config: launchConfig,
            paths: paths,
            newLaunchJar: newLaunchJar,
            legacyJar: legacyJar
        )
        let launchScript = LaunchScriptBuilder.buildLaunchScript(
            instance: instance,
            profile: profile,
            config: launchConfig,
            session: authSession,
            paths: paths,
            target: target
        )
        let env = LaunchScriptBuilder.buildEnvironment(instance: instance, javaPath: selectedJava.path, jvmArgs: jvmArgs)

        runSession.appendLog(LogEntry(level: .launcher, message: "Main class: \(profile.mainClass)"))
        runSession.appendLog(LogEntry(level: .launcher, message: "JVM args: \(censor.censor(jvmArgs.joined(separator: " ")))"))

        // 8. Spawn process and pipe launch script
        let proc = Process()
        proc.currentDirectoryURL = instance.gameRoot
        proc.environment = env

        let wrapperParts = LaunchConfiguration.splitShellArguments(launchConfig.wrapperCommand)
        if let wrapperExe = wrapperParts.first {
            proc.executableURL = URL(fileURLWithPath: wrapperExe)
            proc.arguments = Array(wrapperParts.dropFirst()) + [selectedJava.path] + jvmArgs
        } else {
            proc.executableURL = URL(fileURLWithPath: selectedJava.path)
            proc.arguments = jvmArgs
        }

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        do {
            try proc.run()
        } catch {
            throw LaunchError.processFailedToStart(error.localizedDescription)
        }

        let startedAt = Date()
        runSession.process = proc
        runSession.state = .running(pid: proc.processIdentifier, startedAt: startedAt)
        runSession.appendLog(LogEntry(level: .launcher, message: "Minecraft process ID: \(proc.processIdentifier)"))

        // Write launch script + "launch\n"
        stdinPipe.fileHandleForWriting.write(Data(launchScript.utf8))
        stdinPipe.fileHandleForWriting.write(Data("launch\n".utf8))
        try? stdinPipe.fileHandleForWriting.close()

        // Stream stdout and stderr concurrently
        let outTask = Task.detached {
            var parser = LogParser()
            for try await line in stdoutPipe.fileHandleForReading.bytes.lines {
                let entries = parser.parseLine(censor.censor(line), defaultLevel: .info)
                await MainActor.run { runSession.appendLogs(entries) }
            }
            let remaining = parser.flush()
            await MainActor.run { runSession.appendLogs(remaining) }
        }

        let errTask = Task.detached {
            var parser = LogParser()
            for try await line in stderrPipe.fileHandleForReading.bytes.lines {
                let entries = parser.parseLine(censor.censor(line), defaultLevel: .error)
                await MainActor.run { runSession.appendLogs(entries) }
            }
            let remaining = parser.flush()
            await MainActor.run { runSession.appendLogs(remaining) }
        }

        let exitCode = await withCheckedContinuation { (continuation: CheckedContinuation<Int32, Never>) in
            proc.terminationHandler = { finishedProc in
                continuation.resume(returning: finishedProc.terminationStatus)
            }
        }

        _ = try? await outTask.value
        _ = try? await errTask.value

        let duration = Date().timeIntervalSince(startedAt)
        instanceStore.recordPlaySession(id: instance.id, startedAt: startedAt, duration: duration)

        runSession.process = nil
        if exitCode == 0 {
            runSession.appendLog(LogEntry(level: .launcher, message: "Process exited with code 0."))
            runSession.state = .idle
        } else {
            runSession.appendLog(LogEntry(level: .fatal, message: "Process crashed with exit code \(exitCode)."))
            runSession.state = .crashed(exitCode: exitCode)
        }
    }

    private func resolveJava(
        for instance: MinecraftInstance,
        profile: ResolvedLaunchProfile,
        settings: AppSettings
    ) async throws -> JavaInstall {
        if instance.overrideJavaLocation, !instance.javaPath.isEmpty,
           let checked = await JavaChecker.check(javaPath: instance.javaPath, paths: paths) {
            return checked
        }
        if !settings.automaticJavaSwitch, !settings.javaPath.isEmpty,
           let checked = await JavaChecker.check(javaPath: settings.javaPath, paths: paths) {
            return checked
        }
        let detected = await JavaDiscovery.detectAll(paths: paths)
        if let best = JavaDiscovery.selectBest(from: detected, compatibleMajors: profile.compatibleJavaMajors) {
            return best
        }
        if !settings.javaPath.isEmpty,
           let checked = await JavaChecker.check(javaPath: settings.javaPath, paths: paths) {
            return checked
        }
        throw LaunchError.noJavaFound
    }
}
