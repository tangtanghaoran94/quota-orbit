import Foundation

enum QuotaReader {
    static let sources: [(name: String, script: String?)] = [
        ("Codex", "codex_quota"), ("Antigravity", "antigravity_quota"), ("Gemini App", nil)
    ]

    static func unavailable(_ provider: String, _ message: String) -> QuotaSnapshot {
        QuotaSnapshot(provider: provider, status: "unavailable", message: message,
                      observedAt: nil, items: [])
    }

    static func read(provider: String, script: String?, interactive: Bool = false) -> QuotaSnapshot {
        if provider == "Gemini App" { return GeminiNative.read(interactive: interactive) }
        guard let script, let url = Bundle.main.url(forResource: script, withExtension: "py") else {
            return unavailable(provider, "应用内缺少额度读取器。")
        }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-B", url.path]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return unavailable(provider, "额度读取器未能启动。")
        }
        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationStatus == 0,
              let snapshot = try? JSONDecoder().decode(QuotaSnapshot.self, from: data),
              snapshot.provider == provider else {
            return unavailable(provider, "暂时无法读取额度，点右上角可重试。")
        }
        return snapshot
    }
}

enum QuotaCache {
    private static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("local.quota-orbit.desktop", isDirectory: true)

    private static func file(_ provider: String) -> URL {
        directory.appendingPathComponent(provider).appendingPathExtension("json")
    }

    static func save(_ snapshot: QuotaSnapshot) {
        guard ["ok", "stale"].contains(snapshot.status), !snapshot.items.isEmpty,
              let observed = snapshot.observedAt else { return }
        do {
            if let data = try? Data(contentsOf: file(snapshot.provider)),
               let previous = try? JSONDecoder().decode(QuotaSnapshot.self, from: data),
               let previousTime = previous.observedAt, previousTime > observed { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                   attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(snapshot).write(to: file(snapshot.provider), options: .atomic)
        } catch {
            // The current reading remains usable when the cache is unavailable.
        }
    }

    static func lastReading(_ provider: String, message: String) -> QuotaSnapshot? {
        let now = Date().timeIntervalSince1970
        guard let data = try? Data(contentsOf: file(provider)),
              var cached = try? JSONDecoder().decode(QuotaSnapshot.self, from: data),
              cached.provider == provider, ["ok", "stale"].contains(cached.status),
              let observed = cached.observedAt, (0...86_400).contains(now - observed) else { return nil }
        cached.status = "stale"
        cached.message = message
        for index in cached.items.indices {
            if let reset = cached.items[index].resetAt, reset <= now {
                cached.items[index].percent = nil
                cached.items[index].resetAt = nil
                cached.items[index].detail += " 上次记录的周期已结束。"
            }
        }
        return cached
    }
}
