# JP2ViLiveSub — App Dịch Trực Tiếp Âm Thanh Video Tiếng Nhật Sang Tiếng Việt (iOS / iPadOS)

Ứng dụng gốc viết bằng **Swift / SwiftUI** dành cho **iPhone và iPad** (iOS/iPadOS 17.0+, hỗ trợ đầy đủ iPadOS Split View / Stage Manager), giúp nghe lời thoại tiếng Nhật từ video và hiển thị phụ đề tiếng Việt **theo thời gian thực** qua cửa sổ nổi **Picture-in-Picture (PiP)** đè lên các ứng dụng khác hoặc ngay trong trình phát tích hợp.

---

## Tính Năng Chính

1. **Cửa sổ Phụ đề Nổi (Picture-in-Picture) đè lên mọi app khác**
   - Sử dụng `AVSampleBufferDisplayLayer` + `AVPictureInPictureController` để mở một khung chữ nổi hiển thị phụ đề tiếng Việt (kèm tiếng Nhật gốc và Romaji tùy chọn).
   - Có nút **Play / Pause** ngay trên cửa sổ PiP để tạm dừng hoặc tiếp tục dịch bất kỳ lúc nào.
   - Tùy biến giao diện (`Rạp phim`, `Vàng phụ đề`, `Tương phản cao`, `Xanh đêm`), cỡ chữ, độ đậm nền, và tỉ lệ khung (`2.4:1` thanh ngang gọn hoặc `16:9`).

2. **3 Cách Thu Âm Thanh Video Linh Hoạt**
   - **Chế độ 1 — Âm thanh Hệ thống (ReplayKit Broadcast Extension):** Thu trực tiếp luồng âm thanh nội bộ từ YouTube, Safari, Bilibili, TikTok, Niconico... **ngay cả khi bạn đeo tai nghe** và không bị lẫn tạp âm bên ngoài.
   - **Chế độ 2 — Micro / Loa ngoài:** Thu trực tiếp từ loa iPhone/iPad hoặc TV/loa ngoài. Phù hợp với các app chặn ReplayKit DRM (Netflix, Prime) hoặc khi cài bản `JP2ViLiveSub-Lite.ipa` bằng Apple ID miễn phí.
   - **Chế độ 3 — Trình phát Video & Trình duyệt tích hợp sẵn (Tab `Phát Video`):**
     - Mở video từ **Thư viện Ảnh** hoặc **Tệp (Files)** với `MTAudioProcessingTap` tách âm thanh kỹ thuật số trực tiếp.
     - Trình duyệt Web tích hợp (`YouTube`, `NHK News`, `Bilibili`, `Niconico`, `TVer`) có khung dịch gắn sẵn ở đáy màn hình.

3. **Nhận Dạng Tiếng Nhật Liên Tục Không Giới Hạn 1 Phút**
   - Sử dụng `SFSpeechRecognizer` (`ja-JP`) với chế độ ưu tiên **On-Device (Offline)** khi máy hỗ trợ.
   - Cơ chế xoay vòng phiên thông minh mỗi **48 giây** (hoặc khi có khoảng lặng sau 35 giây) giúp chạy liên tục nhiều giờ không bị ngắt quãng bởi giới hạn 60 giây của Apple.
   - Bộ ổn định câu thoại tiếng Nhật (`SubtitleStabilizer`) tự ngắt theo dấu câu (`。！？`), đuôi câu lịch sự (`です`, `ます`) và khoảng lặng.

4. **Đa Dạng Bộ Máy Dịch Nhật → Việt**
   - **Tự động (Khuyên dùng):** Tự dùng Apple Offline (iOS 18+) khi đang mở app và đã tải gói Nhật–Việt; tự động chuyển sang Online Miễn phí khi chạy nền ở chế độ PiP.
   - **Online Miễn phí:** Không cần API Key, hoạt động ngay lập tức.
   - **Apple Offline (iOS 18+):** Dịch trên chip Neural Engine không cần mạng (có nút tải gói Nhật–Việt trong Cài đặt).
   - **Gemini AI / OpenAI-Compatible LLM / DeepL API:** Nhập API key cá nhân (lưu bảo mật trong **iOS Keychain**) để dịch hội thoại anime/phim theo ngữ cảnh 3 câu gần nhất cực kỳ mượt mà.

5. **Lưu Lịch Sử & Xuất File Phụ Đề**
   - Tự động lưu toàn bộ lời thoại đã dịch kèm mốc thời gian, tìm kiếm nhanh, sao chép 1 chạm, và xuất ra `.SRT`, `.TXT`, hoặc `.JSON`.

---

## Kiến Trúc Thư Mục

```text
├── project.yml                         # Cấu hình XcodeGen (tạo JP2ViLiveSub, BroadcastExtension, Lite, Tests)
├── .github/workflows/build-ipa.yml     # GitHub Actions tự động test & build 3 file IPA/TIPA trên macOS
├── scripts/
│   ├── generate_assets.py              # Tạo AppIcon 1024x1024 & AccentColor
│   ├── build_ipa.sh                    # Script build trực tiếp trên macOS
│   └── verify_project.py               # Kiểm tra toàn diện cú pháp Swift, Plist, Entitlements & Logic
├── Shared/                             # Mã dùng chung giữa App chính & Broadcast Extension
│   ├── AppGroupConfig.swift            # Tự động dò App Group (tương thích cả Sideload đổi Bundle ID)
│   ├── DarwinNotifier.swift            # Thông báo liên tiến trình qua CFNotificationCenter
│   └── AudioPacketProtocol.swift       # Đóng gói PCM + chuyển đổi Stereo/Float/BigEndian -> Mono Int16 LE
├── JP2ViBroadcastExtension/            # ReplayKit Broadcast Upload Extension (< 15 MB RAM)
├── JP2ViLiveSub/                       # Ứng dụng iOS/iPadOS chính
│   ├── Models/                         # AppSettings, KeychainHelper, SubtitleItem & Exporter
│   ├── Audio/                          # BackgroundKeepAlivePlayer, BroadcastAudioServer, Mic, LocalTap
│   ├── Speech/                         # JapaneseSpeechRecognizer, SubtitleStabilizer, RomajiConverter
│   ├── Translation/                    # TranslationRouter, FreeOnline, CustomAI, AppleOnDeviceBridge
│   ├── PiP/                            # SubtitleFrameRenderer, PiPSubtitleController, PiPAnchorView
│   ├── Views/                          # LiveOverlayView, LocalVideoPlayerView, WebBrowser, History, Settings
│   └── App/                            # AppCoordinator, JP2ViLiveSubApp
└── JP2ViLiveSubTests/                  # 4 bộ Unit Test XCTest
```

---

## Cách Xuất File `.ipa` Để Cài Lên iPhone / iPad

Do biên dịch file thực thi ARM64 của iOS bắt buộc cần **Xcode trên macOS**, dự án đã cấu hình sẵn **GitHub Actions miễn phí** (xem chi tiết từng bước bằng tiếng Việt tại [HUONG_DAN_CAI_IPA.md](HUONG_DAN_CAI_IPA.md)):

1. Đẩy thư mục dự án này lên một repository **GitHub** (Public hoặc Private đều dùng miễn phí GitHub Actions).
2. Vào tab **Actions** trên GitHub -> chọn **Build Unsigned iOS IPA (JP2ViLiveSub)** -> chạy (hoặc tự chạy mỗi khi push).
3. Sau ~3 phút, tải xuống gói **Artifacts** `JP2ViLiveSub-iOS-Builds` gồm đủ 3 file:
   - **`JP2ViLiveSub.ipa`**: Bản đầy đủ (có ReplayKit Broadcast thu âm từ YouTube/Safari + PiP nổi).
   - **`JP2ViLiveSub.tipa`**: Dành cho máy cài **TrollStore** (cài vĩnh viễn, full quyền App Group).
   - **`JP2ViLiveSub-Lite.ipa`**: Bản 1 App ID (không chứa Extension — cài cực dễ bằng **Sideloadly / AltStore / SideStore** với Apple ID miễn phí, dùng chế độ Micro/Loa ngoài hoặc Phát Video tích hợp).
