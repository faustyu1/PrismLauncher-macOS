import Foundation

public struct LaunchConfiguration: Sendable {
    public let javaPath: String
    public let javaVersion: JavaVersion
    public let minMemMiB: Int
    public let maxMemMiB: Int
    public let extraJVMArgs: [String]
    public let windowWidth: Int
    public let windowHeight: Int
    public let launchMaximized: Bool
    public let useNativeGLFW: Bool
    public let useNativeOpenAL: Bool
    public let useNativeSDL: Bool
    public let customGLFWPath: String
    public let customOpenALPath: String
    public let customSDLPath: String
    public let wrapperCommand: String
    public let preLaunchCommand: String
    public let postExitCommand: String

    public init(
        javaPath: String,
        javaVersion: JavaVersion,
        minMemMiB: Int = 512,
        maxMemMiB: Int = 4096,
        extraJVMArgs: [String] = [],
        windowWidth: Int = 854,
        windowHeight: Int = 480,
        launchMaximized: Bool = false,
        useNativeGLFW: Bool = false,
        useNativeOpenAL: Bool = false,
        useNativeSDL: Bool = false,
        customGLFWPath: String = "",
        customOpenALPath: String = "",
        customSDLPath: String = "",
        wrapperCommand: String = "",
        preLaunchCommand: String = "",
        postExitCommand: String = ""
    ) {
        self.javaPath = javaPath
        self.javaVersion = javaVersion
        self.minMemMiB = minMemMiB
        self.maxMemMiB = maxMemMiB
        self.extraJVMArgs = extraJVMArgs
        self.windowWidth = windowWidth
        self.windowHeight = windowHeight
        self.launchMaximized = launchMaximized
        self.useNativeGLFW = useNativeGLFW
        self.useNativeOpenAL = useNativeOpenAL
        self.useNativeSDL = useNativeSDL
        self.customGLFWPath = customGLFWPath
        self.customOpenALPath = customOpenALPath
        self.customSDLPath = customSDLPath
        self.wrapperCommand = wrapperCommand
        self.preLaunchCommand = preLaunchCommand
        self.postExitCommand = postExitCommand
    }

    @MainActor
    public static func resolve(for instance: MinecraftInstance, settings: AppSettings, java: JavaInstall) -> LaunchConfiguration {
        let minMem = instance.overrideMemory ? instance.minMemAlloc : settings.minMemAlloc
        let maxMem = instance.overrideMemory ? instance.maxMemAlloc : settings.maxMemAlloc
        let rawArgs = instance.overrideJavaArgs ? instance.jvmArgs : settings.jvmArgs
        let width = instance.overrideWindow ? instance.windowWidth : settings.minecraftWinWidth
        let height = instance.overrideWindow ? instance.windowHeight : settings.minecraftWinHeight
        let maxWin = instance.overrideWindow ? instance.launchMaximized : settings.launchMaximized
        let wrapper = instance.overrideCommands ? instance.wrapperCommand : settings.wrapperCommand
        let pre = instance.overrideCommands ? instance.preLaunchCommand : settings.preLaunchCommand
        let post = instance.overrideCommands ? instance.postExitCommand : settings.postExitCommand

        return LaunchConfiguration(
            javaPath: java.path,
            javaVersion: java.version,
            minMemMiB: minMem,
            maxMemMiB: maxMem,
            extraJVMArgs: splitShellArguments(rawArgs),
            windowWidth: width,
            windowHeight: height,
            launchMaximized: maxWin,
            useNativeGLFW: settings.useNativeGLFW,
            useNativeOpenAL: settings.useNativeOpenAL,
            useNativeSDL: settings.useNativeSDL,
            customGLFWPath: settings.customGLFWPath,
            customOpenALPath: settings.customOpenALPath,
            customSDLPath: settings.customSDLPath,
            wrapperCommand: wrapper,
            preLaunchCommand: pre,
            postExitCommand: post
        )
    }

    public static func splitShellArguments(_ raw: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false

        for ch in raw {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && quote != "'" {
                escaped = true
                continue
            }
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

/// Builds JVM arguments, environment variables, and the `org.prismlauncher.EntryPoint` stdin launch script.
public enum LaunchScriptBuilder {
    public static func buildJVMArguments(
        instance: MinecraftInstance,
        profile: ResolvedLaunchProfile,
        config: LaunchConfiguration,
        paths: PrismPaths,
        newLaunchJar: URL,
        legacyJar: URL?
    ) -> [String] {
        var args: [String] = []
        args.append(contentsOf: config.extraJVMArgs)
        args.append(contentsOf: profile.jvmArgs)

        // macOS Dock icon & name
        let windowTitle = "\(PrismBuildInfo.appName): \(instance.name)"
        args.append("-Xdock:icon=icon.png")
        args.append("-Xdock:name=\"\(windowTitle)\"")

        // Critical macOS LWJGL/GLFW flag for Minecraft 1.13+
        if profile.traits.contains("FirstThreadOnMacOS") {
            args.append("-XstartOnFirstThread")
        }

        // Native library overrides (GLFW / OpenAL / SDL)
        if config.useNativeGLFW && !config.customGLFWPath.isEmpty {
            args.append("-Dorg.lwjgl.glfw.libname=\(config.customGLFWPath)")
        }
        if config.useNativeOpenAL && !config.customOpenALPath.isEmpty {
            args.append("-Dorg.lwjgl.openal.libname=\(config.customOpenALPath)")
        }
        if config.useNativeSDL && !config.customSDLPath.isEmpty {
            args.append("-Dorg.lwjgl.sdl.libname=\(config.customSDLPath)")
        }

        let low = min(config.minMemMiB, config.maxMemMiB)
        let high = max(config.minMemMiB, config.maxMemMiB)
        args.append("-Xms\(low)m")
        args.append("-Xmx\(high)m")

        if config.javaVersion.isModular && profile.traits.contains("legacyServices") {
            args.append("--add-opens")
            args.append("java.base/java.net=ALL-UNNAMED")
        }

        args.append("-Djava.library.path=\(instance.nativesDir.path)")

        // Classpath: [NewLaunchLegacy.jar,] NewLaunch.jar, libraries..., mainJar
        var cp: [String] = []
        if let legacyJar { cp.append(legacyJar.path) }
        cp.append(newLaunchJar.path)
        for lib in profile.libraries {
            cp.append(paths.librariesDir.appendingPathComponent(lib.relativePath).path)
        }
        if let mainJar = profile.mainJar {
            cp.append(paths.librariesDir.appendingPathComponent(mainJar.relativePath).path)
        }

        args.append("-cp")
        args.append(cp.joined(separator: ":"))
        args.append("org.prismlauncher.EntryPoint")
        return args
    }

    public static func buildMinecraftArguments(
        instance: MinecraftInstance,
        profile: ResolvedLaunchProfile,
        session: AuthSession,
        paths: PrismPaths,
        target: MinecraftTarget? = nil
    ) -> [String] {
        var args = profile.minecraftArguments
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }

        for tweaker in profile.tweakers {
            args.append("--tweakClass")
            args.append(tweaker)
        }

        if let target {
            if let addr = target.address, !addr.isEmpty {
                if profile.traits.contains("feature:is_quick_play_multiplayer") {
                    args.append("--quickPlayMultiplayer")
                    args.append("\(addr):\(target.port)")
                } else {
                    args.append("--server")
                    args.append(addr)
                    args.append("--port")
                    args.append(String(target.port))
                }
            } else if let world = target.world, !world.isEmpty,
                      profile.traits.contains("feature:is_quick_play_singleplayer") {
                args.append("--quickPlaySingleplayer")
                args.append(world)
            }
        }

        if session.launchMode == .demo {
            args.append("--demo")
        }

        let assetsIndexName = profile.assetIndex?.id ?? profile.assetsID ?? "legacy"
        let tokenMap: [String: String] = [
            "auth_player_name": session.playerName,
            "version_name": profile.minecraftVersion.isEmpty ? instance.minecraftVersion : profile.minecraftVersion,
            "game_directory": instance.gameRoot.path,
            "assets_root": paths.assetsDir.path,
            "game_assets": paths.assetsDir.appendingPathComponent("virtual/legacy").path,
            "assets_index_name": assetsIndexName,
            "auth_uuid": session.uuid,
            "auth_access_token": session.accessToken,
            "auth_session": session.session,
            "user_type": session.userType,
            "version_type": "release",
            "user_properties": "{}",
            "clientid": "",
            "auth_xuid": ""
        ]

        return args.map { arg in
            var replaced = arg
            for (k, v) in tokenMap {
                replaced = replaced.replacingOccurrences(of: "${\(k)}", with: v)
            }
            return replaced
        }
    }

    public static func buildLaunchScript(
        instance: MinecraftInstance,
        profile: ResolvedLaunchProfile,
        config: LaunchConfiguration,
        session: AuthSession,
        paths: PrismPaths,
        target: MinecraftTarget? = nil
    ) -> String {
        var lines: [String] = []
        if !profile.mainClass.isEmpty {
            lines.append("mainClass \(profile.mainClass)")
        }
        if let applet = profile.appletClass, !applet.isEmpty {
            lines.append("appletClass \(applet)")
        }
        if let target {
            if let addr = target.address, !addr.isEmpty {
                lines.append("serverAddress \(addr)")
                lines.append("serverPort \(target.port)")
            } else if let world = target.world, !world.isEmpty {
                lines.append("worldName \(world)")
            }
        }

        for param in buildMinecraftArguments(instance: instance, profile: profile, session: session, paths: paths, target: nil) {
            lines.append("param \(param)")
        }

        let windowTitle = "\(PrismBuildInfo.appName): \(instance.name)"
        let windowParams = config.launchMaximized ? "maximized" : "\(config.windowWidth)x\(config.windowHeight)"
        lines.append("windowTitle \(windowTitle)")
        lines.append("windowParams \(windowParams)")
        lines.append("launcherBrand PrismLauncher")
        lines.append("launcherVersion \(PrismBuildInfo.version)")
        lines.append("instanceName \(instance.name)")
        lines.append("instanceIconKey \(instance.iconKey)")
        lines.append("instanceIconPath icon.png")
        lines.append("userName \(session.playerName)")
        lines.append("sessionId \(session.session)")

        for trait in profile.traits.sorted() {
            lines.append("traits \(trait)")
        }

        let launcherType = profile.isLegacy ? "legacy" : "standard"
        lines.append("launcher \(launcherType)")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func buildEnvironment(
        instance: MinecraftInstance,
        javaPath: String,
        jvmArgs: [String]
    ) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["INST_NAME"] = instance.name
        env["INST_ID"] = instance.id
        env["INST_DIR"] = instance.directory.path
        env["INST_MC_DIR"] = instance.gameRoot.path
        env["INST_JAVA"] = javaPath
        env["INST_JAVA_ARGS"] = jvmArgs.joined(separator: " ")
        env["NO_COLOR"] = "1"
        if let steam = env["STEAM_DYLD_INSERT_LIBRARIES"], !steam.isEmpty {
            env["DYLD_INSERT_LIBRARIES"] = steam
        }
        for (k, v) in instance.customEnvironmentVariables {
            env[k] = v
        }
        return env
    }
}
