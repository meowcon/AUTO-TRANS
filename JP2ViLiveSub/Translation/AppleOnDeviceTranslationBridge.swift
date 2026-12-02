import Foundation
import SwiftUI

#if canImport(Translation)
import Translation
#endif

enum OfflinePackStatus: Equatable {
    case installed
    case downloadable
    case unsupported
    case requiresIOS18
    case checking

    var displayText: String {
        switch self {
        case .installed:
            return "Đã tải (Sẵn sàng Offline khi mở app)"
        case .downloadable:
            return "Hỗ trợ nhưng chưa tải gói Nhật - Việt"
        case .unsupported:
            return "Thiết bị chưa hỗ trợ cặp Nhật - Việt"
        case .requiresIOS18:
            return "Cần iOS / iPadOS 18.0+ cho Apple Offline"
        case .checking:
            return "Đang kiểm tra gói ngôn ngữ..."
        }
    }
}

#if canImport(Translation)

@available(iOS 18.0, *)
@MainActor
final class AppleTranslationBridgeImpl: ObservableObject {
    struct PendingRequest {
        let id: UUID
        let text: String
        let continuation: CheckedContinuation<String, Error>
    }

    @Published var configuration: TranslationSession.Configuration?
    @Published var packStatus: OfflinePackStatus = .checking

    private var pendingQueue: [PendingRequest] = []
    private var signalContinuation: CheckedContinuation<Void, Never>?
    private var shouldPrepareDownload: Bool = false
    private var isSessionLoopActive: Bool = false

    private let sourceLang = Locale.Language(identifier: "ja")
    private let targetLang = Locale.Language(identifier: "vi")

    var isPackInstalled: Bool {
        packStatus == .installed
    }

    func refreshAvailability() async {
        let availability = LanguageAvailability()
        let status = await availability.status(from: sourceLang, to: targetLang)
        switch status {
        case .installed:
            packStatus = .installed
        case .supported:
            packStatus = .downloadable
        case .unsupported:
            packStatus = .unsupported
        @unknown default:
            packStatus = .unsupported
        }
    }

    func ensureForegroundSessionStarted() {
        if configuration == nil {
            configuration = TranslationSession.Configuration(source: sourceLang, target: targetLang)
        }
    }

    func requestPackDownload() {
        shouldPrepareDownload = true
        if configuration == nil {
            configuration = TranslationSession.Configuration(source: sourceLang, target: targetLang)
        } else {
            configuration?.invalidate()
        }
    }

    func translate(_ text: String) async throws -> String {
        guard isPackInstalled else {
            throw TranslatorError.offlinePackUnavailable
        }

        ensureForegroundSessionStarted()

        let requestID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.pendingQueue.append(
                    PendingRequest(id: requestID, text: text, continuation: continuation)
                )
                self.wakeWorker()

                // Timeout safeguard if SwiftUI .translationTask is suspended or backgrounded
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    self?.failRequestIfStillPending(
                        id: requestID,
                        error: TranslatorError.offlinePackUnavailable
                    )
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.failRequestIfStillPending(id: requestID, error: CancellationError())
            }
        }
    }

    func processRequests(using session: TranslationSession) async {
        isSessionLoopActive = true
        defer {
            isSessionLoopActive = false
            drainPending(with: TranslatorError.offlinePackUnavailable)
        }

        if shouldPrepareDownload {
            shouldPrepareDownload = false
            try? await session.prepareTranslation()
            await refreshAvailability()
        }

        while !Task.isCancelled {
            if let next = popNextRequest() {
                do {
                    let response = try await session.translate(next.text)
                    next.continuation.resume(returning: response.targetText)
                } catch {
                    next.continuation.resume(throwing: error)
                }
            } else {
                await waitForNextRequest()
            }
        }
    }

    private func popNextRequest() -> PendingRequest? {
        guard !pendingQueue.isEmpty else { return nil }
        return pendingQueue.removeFirst()
    }

    private func waitForNextRequest() async {
        guard pendingQueue.isEmpty && !Task.isCancelled else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if !self.pendingQueue.isEmpty || Task.isCancelled {
                    continuation.resume()
                } else {
                    self.signalContinuation = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.wakeWorker()
            }
        }
    }

    private func wakeWorker() {
        let waiter = signalContinuation
        signalContinuation = nil
        waiter?.resume()
    }

    private func failRequestIfStillPending(id: UUID, error: Error) {
        guard let idx = pendingQueue.firstIndex(where: { $0.id == id }) else { return }
        let removed = pendingQueue.remove(at: idx)
        removed.continuation.resume(throwing: error)
    }

    private func drainPending(with error: Error) {
        let waiter = signalContinuation
        signalContinuation = nil
        waiter?.resume()

        let remaining = pendingQueue
        pendingQueue.removeAll()
        for item in remaining {
            item.continuation.resume(throwing: error)
        }
    }
}

#endif

@MainActor
final class AppleTranslationBridge: ObservableObject {
    @Published var packStatus: OfflinePackStatus = .requiresIOS18

    #if canImport(Translation)
    private var storage: AnyObject?

    @available(iOS 18.0, *)
    var impl: AppleTranslationBridgeImpl {
        if let existing = storage as? AppleTranslationBridgeImpl {
            return existing
        }
        let created = AppleTranslationBridgeImpl()
        storage = created
        return created
    }
    #endif

    var isPackInstalled: Bool {
        packStatus == .installed
    }

    func refreshAvailability() async {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            await impl.refreshAvailability()
            packStatus = impl.packStatus
            return
        }
        #endif
        packStatus = .requiresIOS18
    }

    func requestPackDownload() {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            impl.requestPackDownload()
        }
        #endif
    }

    func translate(_ text: String) async throws -> String {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            let result = try await impl.translate(text)
            packStatus = impl.packStatus
            return result
        }
        #endif
        throw TranslatorError.offlinePackUnavailable
    }
}

struct AppleTranslationHostModifier: ViewModifier {
    @ObservedObject var bridge: AppleTranslationBridge

    func body(content: Content) -> some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            content
                .modifier(AppleTranslationInnerModifier(impl: bridge.impl, parentBridge: bridge))
                .task {
                    await bridge.refreshAvailability()
                }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if canImport(Translation)
@available(iOS 18.0, *)
private struct AppleTranslationInnerModifier: ViewModifier {
    @ObservedObject var impl: AppleTranslationBridgeImpl
    @ObservedObject var parentBridge: AppleTranslationBridge

    func body(content: Content) -> some View {
        content
            .translationTask(impl.configuration) { session in
                await impl.processRequests(using: session)
                await MainActor.run {
                    parentBridge.packStatus = impl.packStatus
                }
            }
            .onChange(of: impl.packStatus) { _, newValue in
                parentBridge.packStatus = newValue
            }
    }
}
#endif
