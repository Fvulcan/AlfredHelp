import Foundation

/// Makes sure a local Ollama server is running, and starts one if it is not.
public struct OllamaSupervisor: Sendable {

    /// Orte, an denen ein Programmbündel liegen kann. `~/Programme` steht mit
    /// dabei, weil die Selbstinstallation ohne Administratorrechte genau dorthin
    /// ausweicht (siehe `OllamaInstaller.installLocation`).
    public static var applicationPaths: [String] {
        [
            "/Applications/Ollama.app",
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/Ollama.app").path
        ]
    }

    private static var searchPaths: [String] {
        applicationPaths.map { "\($0)/Contents/Resources/ollama" } + [
            "/usr/local/bin/ollama",
            "/opt/homebrew/bin/ollama",
            "/usr/bin/ollama"
        ]
    }

    public static func executableURL() -> URL? {
        for path in searchPaths where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        // Fall back to whatever the login shell knows about.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v ollama"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        } catch {
            Log.ollama.error("Lookup failed: \(String(describing: error), privacy: .public)")
        }
        return nil
    }

    public static var isInstalled: Bool { executableURL() != nil }

    /// Das Programmbündel, sofern eines vorhanden ist.
    public static var applicationURL: URL? {
        applicationPaths
            .first { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    public static var hasApplication: Bool { applicationURL != nil }

    /// Returns once the server answers, launching it if necessary.
    ///
    /// Starting Ollama is the app's job, not the user's. If Ollama is installed
    /// as an application it is launched that way – it manages its own server
    /// and survives AlfredHelp quitting. Only otherwise is `ollama serve` spawned
    /// as a child process.
    ///
    /// Frisch installiert bringt Ollama allerdings einen Einrichtungsassistenten
    /// mit, der den Dienst so lange nicht startet, bis ihn jemand wegklickt. Ein
    /// versteckt gestartetes Fenster wegklicken kann niemand. Deshalb wird nach
    /// einer kurzen Frist zusätzlich der Server im Bündel direkt gestartet –
    /// derselbe Prozess, nur ohne Assistent davor.
    @discardableResult
    public static func ensureRunning(
        client: OllamaClient,
        timeout: Duration = .seconds(30)
    ) async -> Bool {
        if await client.isReachable() { return true }

        var launchedApplication = false
        if let application = applicationURL {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            // `-g` hält den Fokus beim Gespräch, `-j` startet Ollama zusätzlich
            // ausgeblendet: Ollama bringt inzwischen ein eigenes Fenster mit,
            // und das hat beim Programmstart nichts vor dem Meeting zu suchen.
            // Der Dienst läuft davon unberührt weiter.
            process.arguments = ["-g", "-j", "-a", application.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            launchedApplication = (try? process.run()) != nil
            if launchedApplication {
                Log.ollama.info("Launched Ollama.app hidden in the background")
            }
        }

        // Dem Programm einen Moment geben, bevor der Zweitweg aufgemacht wird.
        if launchedApplication,
           await waitForServer(client: client, timeout: .seconds(10)) {
            return true
        }

        if let executable = executableURL(), await !client.isReachable() {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["serve"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                Log.ollama.info("Started ollama serve")
            } catch {
                Log.ollama.error("Could not start server: \(String(describing: error), privacy: .public)")
                return launchedApplication
                    ? await waitForServer(client: client, timeout: timeout)
                    : false
            }
        } else if !launchedApplication {
            return false
        }

        return await waitForServer(client: client, timeout: timeout)
    }

    private static func waitForServer(client: OllamaClient, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(400))
            if await client.isReachable() { return true }
        }
        return false
    }

    public static var isInstalledAnywhere: Bool {
        hasApplication || isInstalled
    }
}
