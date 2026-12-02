# Hướng Dẫn Build File `.ipa` Miễn Phí Trên GitHub & Cài Lên iPhone / iPad

Vì máy tính đang dùng **Windows** không thể tự biên dịch bộ SDK iOS của Apple (`Xcode` chỉ chạy trên macOS), dự án đã chuẩn bị sẵn quy trình tự động hóa hoàn toàn bằng **GitHub Actions** (miễn phí). Bạn chỉ cần khoảng **3 phút** để nhận file `.ipa` thật chạy được trên mọi iPhone / iPad.

---

## Phần 1: Cách Lấy File `.ipa` Miễn Phí Bằng GitHub Actions (Không Cần Máy Mac)

1. Tạo một tài khoản GitHub (nếu chưa có) và tạo một repository mới (có thể để **Private** hoặc **Public**).
2. Tải toàn bộ mã nguồn trong thư mục `AUTO TRANS` lên repository đó (dùng GitHub Desktop hoặc tải lên trực tiếp trên web GitHub).
   > **Lưu ý:** Đảm bảo thư mục `.github/workflows/build-ipa.yml` được tải lên cùng mã nguồn.
3. Mở trang repository trên trình duyệt -> chọn tab **Actions**.
4. Ở cột bên trái, chọn workflow **`Build Unsigned iOS IPA (JP2ViLiveSub)`** -> bấm **`Run workflow`** (hoặc workflow sẽ tự chạy ngay sau khi bạn push code lên nhánh `main`).
5. Đợi khoảng 2–4 phút cho đến khi hiện dấu tích xanh **Thành công**.
6. Cuộn xuống mục **Artifacts** -> bấm tải **`JP2ViLiveSub-iOS-Builds.zip`** và giải nén ra bạn sẽ có 3 file:
   - `JP2ViLiveSub.ipa` — **Bản Đầy Đủ** (hỗ trợ thu trực tiếp âm thanh từ YouTube/Safari/TikTok qua ReplayKit + Khung PiP nổi).
   - `JP2ViLiveSub.tipa` — **Bản TrollStore** (cài 1 lần dùng vĩnh viễn, hoạt động hoàn hảo cả Broadcast Extension).
   - `JP2ViLiveSub-Lite.ipa` — **Bản Lite (1 App ID)** (không chứa Broadcast Extension, dùng chế độ Micro/Loa ngoài và Tab Phát Video tích hợp).

> Nếu bạn dùng máy Mac thật có cài Xcode: chỉ cần mở Terminal trong thư mục dự án và chạy `./scripts/build_ipa.sh`, các file sẽ xuất ra trong thư mục `dist/`.

---

## Phần 2: Chọn Đúng File Để Cài Lên Thiết Bị Của Bạn

| Công cụ cài đặt | Tài khoản Apple | Nên cài file nào? | Thu âm app khác (ReplayKit)? |
| :--- | :--- | :--- | :--- |
| **TrollStore** (iOS hỗ trợ) | Không cần Apple ID | `JP2ViLiveSub.tipa` | Hoạt động 100% |
| **ESign / Feather / KSign** | Chứng chỉ Developer / P12 | `JP2ViLiveSub.ipa` | Hoạt động 100% |
| **Xcode (cắm dây USB)** | Free hoặc Paid Apple ID | Mở bằng `xcodegen` & Run | Hoạt động 100% |
| **Sideloadly / AltStore / SideStore** | **Apple ID miễn phí** | `JP2ViLiveSub-Lite.ipa` *(khuyên dùng)* hoặc thử `JP2ViLiveSub.ipa` | Bản Lite dùng Micro/Loa & Tab Phát Video; Bản Full đôi khi bị Free Apple ID chặn App Group |

### Lưu ý khi cài bằng Apple ID miễn phí (AltStore / SideStore / Sideloadly):
- Tài khoản Apple miễn phí giới hạn tối đa **3 App ID hoạt động cùng lúc** và đôi khi không cấp quyền **App Group** cho Broadcast Extension.
- Nếu cài `JP2ViLiveSub.ipa` mà app báo lỗi không tạo được App Group khi nhấn thu âm hệ thống:
  1. Trong ứng dụng, chuyển sang chế độ **Micro / Loa ngoài** (hoặc dùng Tab **Phát Video** tích hợp sẵn để mở file video / YouTube Web), **HOẶC**
  2. Cài file **`JP2ViLiveSub-Lite.ipa`** (chỉ tốn 1 App ID, nhẹ, ổn định tuyệt đối trên Apple ID miễn phí).

---

## Phần 3: Hướng Dẫn Sử Dụng Nhanh Trên iPhone / iPad

### Cách 1: Dịch video từ YouTube / Safari / Bilibili / TikTok bằng Khung Nổi (PiP)
1. Mở app **JP2Vi Sub**.
2. Ở tab **Dịch Nổi**, nhấn nút **`Mở Khung Phụ Đề Nổi (PiP)`**. Một cửa sổ chữ nổi sẽ hiện ra.
3. Nhấn nút **`Bắt đầu thu Âm thanh Hệ thống`** -> chọn **`JP2Vi Live Audio`** -> nhấn **`Bắt đầu truyền phát`**.
4. Thu nhỏ app và mở **YouTube, Safari, Bilibili...** rồi phát video tiếng Nhật.
5. Kéo thả hoặc phóng to/thu nhỏ cửa sổ PiP đến vị trí thuận mắt (có thể bấm nút Play/Pause ngay trên khung PiP để tạm ngừng dịch).

> **Mẹo trên iPad:** Bạn còn có thể dùng tính năng **Split View** (chia đôi màn hình) hoặc **Slide Over** để đặt JP2Vi Sub cạnh Safari/YouTube!

### Cách 2: Dịch video phát qua Loa ngoài / TV / PC (hoặc khi dùng Bản Lite)
1. Chọn nguồn âm thanh là **`Micro / Loa`**.
2. Mở khung **PiP** (nếu muốn nổi trên màn hình).
3. Nhấn **`Bắt đầu nghe & dịch trực tiếp`** và cho video phát tiếng Nhật.

### Cách 3: Xem và dịch trực tiếp Video lưu trên máy (kể cả khi đeo tai nghe)
1. Chuyển sang tab **`Phát Video`** -> mục **`Video trên máy`**.
2. Chọn video từ **Ảnh** hoặc **Tệp (Files)**.
3. Ứng dụng sẽ tách âm thanh trực tiếp từ video (không cần bật loa ngoài, không thu tạp âm phòng) và hiện phụ đề tiếng Việt ngay dưới khung video.
4. Khi xem xong có thể nhấn **`Xuất SRT`** để lưu lại toàn bộ file phụ đề.
