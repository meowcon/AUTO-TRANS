import Foundation
import CoreFoundation

public enum DarwinNotificationName {
    public static let broadcastStarted = "com.jp2vi.livesub.broadcast.started"
    public static let broadcastStopped = "com.jp2vi.livesub.broadcast.stopped"
    public static let hostReady = "com.jp2vi.livesub.host.ready"
    public static let ringUpdated = "com.jp2vi.livesub.ring.updated"
}

public final class DarwinNotifier {
    public static let shared = DarwinNotifier()

    private let lock = NSLock()
    private var handlers: [String: [UUID: () -> Void]] = [:]
    private var registeredCFNames: Set<String> = []

    private init() {}

    public func post(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(rawValue: name as CFString),
            nil,
            nil,
            true
        )
    }

    @discardableResult
    public func addObserver(for name: String, handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        var needsRegistration = false

        lock.lock()
        var nameMap = handlers[name] ?? [:]
        nameMap[token] = handler
        handlers[name] = nameMap
        if !registeredCFNames.contains(name) {
            registeredCFNames.insert(name)
            needsRegistration = true
        }
        lock.unlock()

        if needsRegistration {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterAddObserver(
                center,
                Unmanaged.passUnretained(self).toOpaque(),
                darwinCallback,
                name as CFString,
                nil,
                .deliverImmediately
            )
        }

        return token
    }

    public func removeObserver(for name: String, token: UUID) {
        var shouldUnregister = false

        lock.lock()
        if var nameMap = handlers[name] {
            nameMap.removeValue(forKey: token)
            if nameMap.isEmpty {
                handlers.removeValue(forKey: name)
                registeredCFNames.remove(name)
                shouldUnregister = true
            } else {
                handlers[name] = nameMap
            }
        }
        lock.unlock()

        if shouldUnregister {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterRemoveObserver(
                center,
                Unmanaged.passUnretained(self).toOpaque(),
                CFNotificationName(rawValue: name as CFString),
                nil
            )
        }
    }

    fileprivate func dispatch(name: String) {
        lock.lock()
        let callbacks = handlers[name]?.values.map { $0 } ?? []
        lock.unlock()

        for callback in callbacks {
            callback()
        }
    }
}

private let darwinCallback: CFNotificationCallback = { _, observer, cfName, _, _ in
    guard let observer = observer, let cfName = cfName else { return }
    let notifier = Unmanaged<DarwinNotifier>.fromOpaque(observer).takeUnretainedValue()
    let name = cfName.rawValue as String
    notifier.dispatch(name: name)
}
