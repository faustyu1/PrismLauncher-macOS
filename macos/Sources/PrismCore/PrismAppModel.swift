import Foundation
import Observation

public struct BackgroundTaskStatus: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var detail: String
    public var progress: Double? // nil = indeterminate

    public init(id: UUID = UUID(), title: String, detail: String = "", progress: Double? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.progress = progress
    }
}

@MainActor
@Observable
public final class PrismAppModel {
    public let paths: PrismPaths
    public let settings: AppSettings
    public let instanceStore: InstanceStore
    public let accountStore: AccountStore
    public let metaClient: MetaClient
    public let authEngine: AuthEngine
    public let downloadManager: DownloadManager
    public let javaDownloader: JavaDownloader
    public let launchCoordinator: LaunchCoordinator
    public let modrinthClient: ModrinthClient
    public let curseForgeClient: CurseForgeClient

    public var detectedJavas: [JavaInstall] = []
    public var isScanningJava: Bool = false
    public var newsItems: [NewsItem] = []
    public var backgroundTasks: [BackgroundTaskStatus] = []
    public var bannerError: String?
    public var pendingImportURL: URL?

    public init(paths: PrismPaths = PrismPaths.resolveDefault()) {
        self.paths = paths
        let demoMode = PrismPaths.isDemoMode() && paths.dataRoot == DemoStorageSeeder.defaultDemoDirectory
        if demoMode {
            try? FileManager.default.removeItem(at: paths.dataRoot)
        }
        try? paths.ensureDirectoriesExist()
        self.settings = AppSettings(paths: paths)
        self.instanceStore = InstanceStore(paths: paths)
        self.accountStore = AccountStore(paths: paths)
        self.metaClient = MetaClient(paths: paths)
        self.authEngine = AuthEngine()
        self.downloadManager = DownloadManager()
        self.javaDownloader = JavaDownloader(paths: paths)
        self.modrinthClient = ModrinthClient()
        self.curseForgeClient = CurseForgeClient()
        self.launchCoordinator = LaunchCoordinator(
            paths: paths,
            metaClient: self.metaClient,
            authEngine: self.authEngine,
            downloadManager: self.downloadManager
        )
        if demoMode {
            _ = try? DemoStorageSeeder.seed(into: self)
        }
    }

    public func startupTasks() async {
        await refreshJavaInstallations()
        if settings.showNews {
            newsItems = await NewsClient.fetchLatest(limit: 4)
        }
    }

    public func refreshJavaInstallations() async {
        isScanningJava = true
        defer { isScanningJava = false }
        detectedJavas = await JavaDiscovery.detectAll(paths: paths)
        if settings.javaPath.isEmpty, let best = JavaDiscovery.selectBest(from: detectedJavas, compatibleMajors: [21, 17, 25]) {
            settings.javaPath = best.path
        }
    }

    public func launch(instance: MinecraftInstance, mode: LaunchMode = .normal, target: MinecraftTarget? = nil) {
        launchCoordinator.launch(
            instance: instance,
            mode: mode,
            account: accountStore.defaultAccount,
            target: target,
            settings: settings,
            accountStore: accountStore,
            instanceStore: instanceStore
        )
    }

    public func kill(instanceID: String) {
        launchCoordinator.kill(instanceID: instanceID)
    }

    @discardableResult
    public func beginBackgroundTask(title: String, detail: String = "", progress: Double? = nil) -> UUID {
        let status = BackgroundTaskStatus(title: title, detail: detail, progress: progress)
        backgroundTasks.append(status)
        return status.id
    }

    public func updateBackgroundTask(id: UUID, detail: String, progress: Double?) {
        guard let idx = backgroundTasks.firstIndex(where: { $0.id == id }) else { return }
        backgroundTasks[idx].detail = detail
        backgroundTasks[idx].progress = progress
    }

    public func endBackgroundTask(id: UUID) {
        backgroundTasks.removeAll { $0.id == id }
    }
}
