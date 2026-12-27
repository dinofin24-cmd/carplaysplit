# CarPlaySplit v0.2.0 (iPhone 11 / 11 Pro Max · iOS 26.0.1 · Dopamine 3.0 Rootless)

Tweak chia đôi màn hình **Apple CarPlay** tối ưu chuyên biệt cho **iPhone 11 & iPhone 11 Pro Max (A13 · 4GB RAM · OLED `@3x`)** chạy **iOS 26.0.1 · Dopamine 3.0 Rootless**, cài đặt và cập nhật **100% trực tiếp trên iPhone qua Sileo không cần PC**.

---

## Cài đặt nhanh qua Sileo (Không cần PC)

1. Mở **Sileo** trên iPhone 11 / 11 Pro Max → mục **Nguồn (Sources)** → bấm **`+`** và thêm:
   ```text
   https://dinofin24-cmd.github.io/CarPlaySplit/
   ```
   *(Hoặc mở link trên bằng Safari trên iPhone và bấm nút **Thêm vào Sileo**).*
2. Tìm và cài **`CarPlaySplit`** → **Respring**.
3. Mở **Cài đặt → CarPlaySplit** *(trên Dopamine 3.0 / iOS 26, nếu không thấy ở màn chính Cài đặt thì vào **Cài đặt → Cài đặt chung → CarPlaySplit**)*:
   - Bấm **"Bật / Tắt Giả lập CarPlay ngay trên iPhone"** để test chia đôi ngay tại bàn.
   - Bấm **"Xem & Sao chép Báo cáo iOS 26 / Log"** để lấy báo cáo runtime bằng **1 chạm Sao chép** (không cần máy tính hay SSH).

---

## Bộ tính năng đã tinh gọn cho iPhone 11 Pro Max (4GB RAM · OLED `@3x`)

| Nhóm tính năng | Trạng thái mặc định | Ghi chú kỹ thuật |
| :--- | :---: | :--- |
| **Hybrid Split + Dual Split** | **BẬT** | Hybrid giữ CarPlay gốc Trái + App iPhone Phải (nhẹ RAM nhất); Dual chia đôi 2 App iPhone (`40:60`, `50:50`, `60:40`, `70:30`, kéo vạch giữa, chạm đúp đổi bên). |
| **Tối ưu GPU `@3x` + 24/30 FPS + Deep Map Freeze** | **BẬT** | Khóa `logicalH <= 680pt` giảm ~48% VRAM Metal `@3x`, khóa 24 FPS bản đồ / 30 FPS media, đóng băng GPU + GPS bản đồ ẩn. |
| **Khóa màn OLED đen 0 mW vẫn chạy GPU mượt** | **BẬT** | Đợi `1.2s` sau khi đèn nền tắt (`backlightFactor < 0.05`) rồi mới mở khóa GPU pipeline (`BKSDisplayServicesSetScreenBlanked(0)`) — chống burn-in OLED. |
| **Trộn âm thanh giữ nút vô-lăng** | **BẬT** | Chỉ gắn `MixWithOthers + DuckOthers` cho App Bản đồ; YouTube/Spotify giữ quyền Now Playing nên nút Next/Prev/Play-Pause trên vô-lăng hoạt động zin. |
| **Fix CarPlay không dây & Camera 360°/lùi** | **BẬT** | Gỡ khóa `UIScreen.isCaptured` + chặn ép AirPlay đen màn + tự phát lại media sau camera lùi. |
| **1 màn Cinema Full-Screen + `← Trở về`** | **BẬT** | Thanh điều khiển tua/phát tự thu gọn + nút `← Trở về` luôn hiện góc trái trên. |
| **Bàn phím cảm ứng trên màn xe** | **BẬT** | Hiện tự động khi chạm ô tìm kiếm (YouTube, Maps, Waze, Safari…). |
| **YouTube 2 cột kiểu iPad (1 màn)** | **TẮT** | Có công tắc bật trong Cài đặt nếu muốn (mặc định tắt để tiết kiệm RAM `@3x`). |
| **Bong bóng tốc độ nổi (Speed Bubble)** | **TẮT** | Mặc định tắt để không nuôi ngầm thêm app bản đồ + GPS. |

---

## Kiến trúc 3 Dylib + PreferenceBundle (`arm64 + arm64e` fat binary)

- `CarPlaySplitSB.dylib` (`com.apple.springboard`): Dynamic `UIRootSceneWindow` subclass, Dual/Hybrid/Cinema engine, `@3x` VRAM cap, OLED post-lock GPU unblank, On-Car Keyboard, UDP IPC hub (`127.0.0.1:49821`).
- `CarPlaySplitCarPlay.dylib` (`com.apple.CarPlayApp`): Đo vùng hiển thị thực (không che Dock CarPlay), co `additionalSafeAreaInsets` cho chế độ Hybrid, bắt sự kiện Camera lùi/360°.
- `CarPlaySplitClient.dylib` (`com.apple.UIKit` → chỉ kích hoạt trong User apps + Maps/Safari): Audio Mixing giữ nút vô-lăng, Fix Wireless, Camera return auto-resume, 24/30 FPS cap, Deep Map Freeze, Keyboard bridge.
- `CarPlaySplitPrefs.bundle`: Giao diện Cài đặt tiếng Việt + Trình xem & Copy Báo cáo Runtime iOS 26 / `CarPlaySplit.log` ngay trên iPhone.

---

## Giấy phép & Ghi nhận

Apache-2.0. Lấy cảm hứng nghiên cứu kiến trúc từ [EthanArbuckle/carplay-cast](https://github.com/EthanArbuckle/carplay-cast) và [hongson117/carair](https://github.com/hongson117/carair).
