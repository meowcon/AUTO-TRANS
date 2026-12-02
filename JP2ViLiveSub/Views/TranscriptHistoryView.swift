import SwiftUI
import UIKit

struct TranscriptHistoryView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var searchText: String = ""
    @State private var showClearConfirm: Bool = false
    @State private var copiedBanner: Bool = false

    private var filteredItems: [SubtitleItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else {
            return coordinator.history.reversed()
        }
        return coordinator.history.reversed().filter { item in
            item.vietnameseText.lowercased().contains(query)
                || item.japaneseText.lowercased().contains(query)
                || item.romajiText.lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if coordinator.history.isEmpty {
                    ContentUnavailableView(
                        "Chưa có lời thoại nào",
                        systemImage: "text.bubble",
                        description: Text("Các câu dịch tiếng Nhật sang tiếng Việt sẽ được lưu tại đây để bạn tra cứu hoặc xuất file .SRT.")
                    )
                } else {
                    List {
                        ForEach(filteredItems) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(String(SubtitleExporter.formatSRTTimestamp(item.startTime).prefix(8)))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Text(item.engineName)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.12))
                                        .foregroundColor(.accentColor)
                                        .clipShape(Capsule())
                                }

                                Text(item.vietnameseText)
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(.primary)

                                if !item.japaneseText.isEmpty {
                                    Text(item.japaneseText)
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }

                                if !item.romajiText.isEmpty {
                                    Text(item.romajiText)
                                        .font(.caption.monospaced())
                                        .foregroundColor(.secondary.opacity(0.85))
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                UIPasteboard.general.string = "\(item.vietnameseText)\n\(item.japaneseText)"
                                showCopiedFeedback()
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .searchable(text: $searchText, prompt: "Tìm câu tiếng Việt hoặc tiếng Nhật...")
            .navigationTitle("Lịch Sử (\(coordinator.history.count))")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !coordinator.history.isEmpty {
                        Menu {
                            if let srtURL = createTempExportFile(ext: "srt") {
                                ShareLink(item: srtURL) {
                                    Label("Xuất phụ đề .SRT", systemImage: "captions.bubble")
                                }
                            }
                            if let txtURL = createTempExportFile(ext: "txt") {
                                ShareLink(item: txtURL) {
                                    Label("Xuất văn bản .TXT", systemImage: "doc.plaintext")
                                }
                            }
                            if let jsonURL = createTempExportFile(ext: "json") {
                                ShareLink(item: jsonURL) {
                                    Label("Xuất dữ liệu .JSON", systemImage: "curlybraces")
                                }
                            }
                            Divider()
                            Button {
                                UIPasteboard.general.string = SubtitleExporter.exportTXT(
                                    items: coordinator.history,
                                    includeJapanese: true,
                                    includeRomaji: false
                                )
                                showCopiedFeedback()
                            } label: {
                                Label("Sao chép toàn bộ", systemImage: "doc.on.doc")
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }

                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if copiedBanner {
                    Text("Đã sao chép vào bộ nhớ tạm")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.8))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .confirmationDialog(
                "Xóa toàn bộ lịch sử phụ đề?",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("Xóa tất cả", role: .destructive) {
                    coordinator.clearHistory()
                }
                Button("Hủy", role: .cancel) {}
            }
        }
    }

    private func showCopiedFeedback() {
        withAnimation {
            copiedBanner = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation {
                copiedBanner = false
            }
        }
    }

    private func createTempExportFile(ext: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("JP2ViSub_LichSu.\(ext)")

        switch ext {
        case "srt":
            let content = SubtitleExporter.exportSRT(items: coordinator.history, includeJapanese: true)
            try? content.write(to: url, atomically: true, encoding: .utf8)
            return url
        case "txt":
            let content = SubtitleExporter.exportTXT(
                items: coordinator.history,
                includeJapanese: true,
                includeRomaji: true
            )
            try? content.write(to: url, atomically: true, encoding: .utf8)
            return url
        case "json":
            guard let data = SubtitleExporter.exportJSON(items: coordinator.history) else { return nil }
            try? data.write(to: url, options: .atomic)
            return url
        default:
            return nil
        }
    }
}
