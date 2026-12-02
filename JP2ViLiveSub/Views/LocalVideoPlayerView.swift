import SwiftUI
import UIKit
import AVKit
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

struct PickedMovieTransfer: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("jp2vi_video_\(UUID().uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

struct AVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerContainerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let view = PlayerContainerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

struct LocalVideoPlayerView: View {
    @ObservedObject var coordinator: AppCoordinator

    @State private var player: AVPlayer?
    @State private var isPlaying: Bool = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var timeObserverToken: Any?
    @State private var loadedFileName: String = ""
    @State private var isLoadingMedia: Bool = false
    @State private var localError: String?

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter: Bool = false
    @State private var isExpandedPlayer: Bool = false

    var body: some View {
        VStack(spacing: 12) {
            if let player = player {
                playerStage(player: player)
                transportControls(player: player)
            } else {
                emptyPickerPlaceholder
            }

            sourcePickerButtons
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem = newItem else { return }
            Task { await loadFromPhotosPicker(newItem) }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .avi],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    Task { await loadFromSecurityScopedFile(url) }
                }
            case .failure(let error):
                localError = "Không mở được tệp: \(error.localizedDescription)"
            }
        }
        .onDisappear {
            cleanupPlayer()
        }
    }

    // MARK: - Video Stage + Live Subtitle Overlay

    private func playerStage(player: AVPlayer) -> some View {
        ZStack(alignment: .bottom) {
            AVPlayerLayerView(player: player)
                .frame(maxWidth: .infinity)
                .frame(height: isExpandedPlayer ? 360 : 230)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            // Top filename & expand button
            VStack {
                HStack {
                    if !loadedFileName.isEmpty {
                        Text(loadedFileName)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.55))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isExpandedPlayer.toggle()
                        }
                    } label: {
                        Image(systemName: isExpandedPlayer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                            .padding(8)
                            .background(Color.black.opacity(0.6))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                }
                .padding(10)
                Spacer()
            }

            // Live Translated Subtitle Banner overlaid at bottom of video
            VStack(spacing: 4) {
                Text(
                    coordinator.activeVietnamese.isEmpty
                        ? "Nhấn Play để nghe và dịch lời thoại tiếng Nhật..."
                        : coordinator.activeVietnamese
                )
                .font(.system(size: 17 * coordinator.settings.fontSizeScale, weight: .bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .shadow(color: .black, radius: 3, y: 1)

                if coordinator.settings.displayMode != .vietnameseOnly,
                   !coordinator.activeJapanese.isEmpty {
                    Text(coordinator.activeJapanese)
                        .font(.system(size: 13 * coordinator.settings.fontSizeScale, weight: .medium))
                        .foregroundColor(Color(red: 0.99, green: 0.83, blue: 0.40))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(8)
        }
    }

    private func transportControls(player: AVPlayer) -> some View {
        VStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { currentTime },
                    set: { newVal in
                        currentTime = newVal
                        let cm = CMTime(seconds: newVal, preferredTimescale: 600)
                        player.seek(to: cm)
                    }
                ),
                in: 0...max(1, duration)
            )

            HStack {
                Text(verbatim: String(SubtitleExporter.formatSRTTimestamp(currentTime).prefix(8)))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                Text(verbatim: String(SubtitleExporter.formatSRTTimestamp(duration).prefix(8)))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 22) {
                Button {
                    seekBy(-10, player: player)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.title2)
                }

                Button {
                    togglePlayback(player: player)
                } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(.accentColor)
                }

                Button {
                    seekBy(10, player: player)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.title2)
                }

                Spacer()

                if let exportURL = prepareSRTFile() {
                    ShareLink(item: exportURL) {
                        Label("Xuất SRT", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyPickerPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundColor(.accentColor)
            Text("Mở Video Tiếng Nhật Từ Máy")
                .font(.headline)
            Text("Âm thanh được tách trực tiếp (kể cả khi đeo tai nghe) và dịch phụ đề tiếng Việt ngay dưới khung video.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            if isLoadingMedia {
                ProgressView("Đang nạp video...")
            }

            if let localError = localError {
                Text(localError)
                    .font(.caption)
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 230)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var sourcePickerButtons: some View {
        HStack(spacing: 12) {
            PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                Label("Chọn từ Ảnh", systemImage: "photo.on.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)

            Button {
                showFileImporter = true
            } label: {
                Label("Chọn từ Tệp", systemImage: "folder.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - Media Loading & Audio Tap

    private func loadFromPhotosPicker(_ item: PhotosPickerItem) async {
        isLoadingMedia = true
        localError = nil
        defer { isLoadingMedia = false }

        do {
            if let movie = try await item.loadTransferable(type: PickedMovieTransfer.self) {
                await startPlayingVideo(url: movie.url, title: "Video Thư viện Ảnh")
            } else {
                localError = "Không đọc được định dạng video này."
            }
        } catch {
            localError = "Lỗi tải video: \(error.localizedDescription)"
        }
    }

    private func loadFromSecurityScopedFile(_ url: URL) async {
        isLoadingMedia = true
        localError = nil
        defer { isLoadingMedia = false }

        let granted = url.startAccessingSecurityScopedResource()
        defer {
            if granted { url.stopAccessingSecurityScopedResource() }
        }

        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        let localCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("jp2vi_import_\(UUID().uuidString).\(ext)")

        do {
            if FileManager.default.fileExists(atPath: localCopy.path) {
                try FileManager.default.removeItem(at: localCopy)
            }
            try FileManager.default.copyItem(at: url, to: localCopy)
            await startPlayingVideo(url: localCopy, title: url.lastPathComponent)
        } catch {
            localError = "Không sao chép được tệp video: \(error.localizedDescription)"
        }
    }

    private func startPlayingVideo(url: URL, title: String) async {
        cleanupPlayer()

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        self.player = newPlayer
        self.loadedFileName = title

        let speechOK = await coordinator.startLocalVideoSpeechCapture()
        if speechOK {
            let coord = coordinator
            let tapAttached = await LocalVideoAudioTap.attach(to: item) { buffer, rms in
                coord.feedExternalAudioBuffer(buffer, rms: rms)
            }
            if !tapAttached {
                localError = "Video không có track âm thanh hoặc không gắn được bộ tách âm."
            }
        }

        if let assetDuration = try? await item.asset.load(.duration) {
            let secs = CMTimeGetSeconds(assetDuration)
            if secs.isFinite && secs > 0 {
                self.duration = secs
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let secs = CMTimeGetSeconds(time)
            if secs.isFinite {
                Task { @MainActor in
                    self.currentTime = secs
                }
            }
        }

        newPlayer.play()
        isPlaying = true
    }

    private func togglePlayback(player: AVPlayer) {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    private func seekBy(_ delta: Double, player: AVPlayer) {
        let target = max(0, min(max(1, duration), currentTime + delta))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        currentTime = target
    }

    private func cleanupPlayer() {
        if let token = timeObserverToken, let existing = player {
            existing.removeTimeObserver(token)
            timeObserverToken = nil
        }
        player?.pause()
        player = nil
        isPlaying = false
        coordinator.stopLocalVideoSpeechCapture()
    }

    private func prepareSRTFile() -> URL? {
        let srt = SubtitleExporter.exportSRT(items: coordinator.history, includeJapanese: true)
        guard !srt.isEmpty else { return nil }
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("JP2ViSub_PhuDe.srt")
        try? srt.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }
}
