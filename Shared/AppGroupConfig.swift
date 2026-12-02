import Foundation

public struct BroadcastStatusSnapshot: Codable, Equatable {
    public let isActive: Bool
    public let timestamp: TimeInterval
    public let sampleRate: UInt32
    public let packetsSent: UInt64
    public let rmsLevel: Float
    public let transport: String
    public let errorMessage: String?

    public init(
        isActive: Bool,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        sampleRate: UInt32 = 44100,
        packetsSent: UInt64 = 0,
        rmsLevel: Float = 0,
        transport: String = "socket",
        errorMessage: String? = nil
    ) {
        self.isActive = isActive
        self.timestamp = timestamp
        self.sampleRate = sampleRate
        self.packetsSent = packetsSent
        self.rmsLevel = rmsLevel
        self.transport = transport
        self.errorMessage = errorMessage
    }
}

public struct AppGroupDiagnostic: Equatable {
    public let bundleID: String
    public let baseBundleID: String
    public let resolvedGroupID: String?
    public let containerPath: String?
    public let socketPath: String?
    public let socketPathUTF8Bytes: Int
    public let isAvailable: Bool
    public let testedCandidates: [String]
}

public enum AppGroupConfig {
    public static let defaultGroupID = "group.com.jp2vi.livesub"
    public static let defaultMainBundleID = "com.jp2vi.livesub"
    public static let extensionSuffix = ".BroadcastExtension"
    public static let socketFileName = "a.sock"
    public static let ringFileName = "a.ring"
    public static let statusFileName = "b.json"

    // Shared UserDefaults keys
    public static let includeMicInBroadcastKey = "jp2vi.shared.includeMicInBroadcast"
    public static let broadcastSessionIDKey = "jp2vi.shared.broadcastSessionID"

    /// Maximum byte length allowed inside `sockaddr_un.sun_path` on Darwin (104 including NUL).
    public static let maxUnixSocketPathUTF8Bytes = 103

    public static var currentBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? defaultMainBundleID
    }

    public static var baseBundleIdentifier: String {
        let bundleID = currentBundleIdentifier
        if bundleID.hasSuffix(extensionSuffix) {
            return String(bundleID.dropLast(extensionSuffix.count))
        }
        return bundleID
    }

    public static func broadcastExtensionBundleID() -> String {
        "\(baseBundleIdentifier)\(extensionSuffix)"
    }

    /// Ordered candidate App Group identifiers, supporting both standard builds
    /// and dynamic sideloading (AltStore / SideStore / Sideloadly) bundle-ID mangling.
    public static func candidateGroupIdentifiers() -> [String] {
        var candidates: [String] = []
        let dynamicGroup = "group.\(baseBundleIdentifier)"
        candidates.append(dynamicGroup)

        if let infoGroup = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
           !infoGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidates.append(infoGroup)
        }

        candidates.append(defaultGroupID)

        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    public static func resolveContainerURL() -> (groupID: String, url: URL)? {
        let fm = FileManager.default
        for candidate in candidateGroupIdentifiers() {
            if let url = fm.containerURL(forSecurityApplicationGroupIdentifier: candidate) {
                return (candidate, url)
            }
        }
        return nil
    }

    public static func socketPath() -> String? {
        guard let (_, url) = resolveContainerURL() else { return nil }
        return url.appendingPathComponent(socketFileName).path
    }

    public static func ringFileURL() -> URL? {
        guard let (_, url) = resolveContainerURL() else { return nil }
        return url.appendingPathComponent(ringFileName)
    }

    public static func statusFileURL() -> URL? {
        guard let (_, url) = resolveContainerURL() else { return nil }
        return url.appendingPathComponent(statusFileName)
    }

    public static func sharedDefaults() -> UserDefaults? {
        guard let (groupID, _) = resolveContainerURL() else { return nil }
        return UserDefaults(suiteName: groupID)
    }

    public static func diagnostic() -> AppGroupDiagnostic {
        let candidates = candidateGroupIdentifiers()
        let resolved = resolveContainerURL()
        let sockPath = resolved?.url.appendingPathComponent(socketFileName).path
        let sockBytes = sockPath?.utf8.count ?? 0
        return AppGroupDiagnostic(
            bundleID: currentBundleIdentifier,
            baseBundleID: baseBundleIdentifier,
            resolvedGroupID: resolved?.groupID,
            containerPath: resolved?.url.path,
            socketPath: sockPath,
            socketPathUTF8Bytes: sockBytes,
            isAvailable: resolved != nil,
            testedCandidates: candidates
        )
    }

    public static func writeStatus(_ snapshot: BroadcastStatusSnapshot) {
        guard let url = statusFileURL() else { return }
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public static func readStatus() -> BroadcastStatusSnapshot? {
        guard let url = statusFileURL(),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(BroadcastStatusSnapshot.self, from: data)
    }
}
