# WorldCup Live ⚽️

App macOS một màn hình theo dõi **FIFA World Cup 2026**: lịch thi đấu, kết quả các trận đã đá, và tỉ số **realtime**.

## Tính năng
- **Một màn hình** chia 3 mục: 🔴 Đang đá · 📅 Sắp diễn ra · ✅ Đã kết thúc.
- **Tỉ số realtime**: tự động làm mới mỗi 30 giây.
- **Notification** khi: trận bắt đầu (kickoff), tỉ số thay đổi (bàn thắng), và kết thúc trận.
- Logo đội bóng, giờ thi đấu (local), trạng thái trực tiếp (phút thi đấu / HT / FT).
- Giao diện tối, gradient World Cup, badge cache trong RAM.

## API & chiến lược lấy dữ liệu
[TheSportsDB](https://www.thesportsdb.com) — **miễn phí**, key công khai `3`, giải FIFA World Cup (league `4429`).

Free tier có 2 giới hạn quan trọng đã được xử lý:
1. **Rate limit** ~30 req/phút, hard 2 req/giây → app **nối tiếp mọi request, giãn ≥2s**, retry backoff khi gặp 429.
2. **Mỗi endpoint chỉ trả ~10 kết quả và trả tập con khác nhau** → không endpoint theo ngày/vòng nào cho đủ lịch (vd `eventsday` ngày 14/6 sót Netherlands–Japan).

→ Giải pháp: gom dữ liệu **theo từng đội** (`eventslast` + `eventsnext`) rồi **union, dedup theo `idEvent`** vào một event-store duy nhất. Match đã thấy không bao giờ biến mất. UI fill dần (progressive) trong lúc enrich.

- **Live tier** (45s): chỉ refetch hôm nay → tỉ số trực tiếp nhanh.
- **Full tier** (10 phút): quét lại cửa sổ ngày + enrich tất cả đội.

## Build & chạy
```bash
./build_app.sh
open "dist/WorldCup Live.app"
```
Yêu cầu: macOS 13+, Swift 6 (CommandLineTools đủ — không cần Xcode đầy đủ).

Lần đầu chạy, macOS sẽ hỏi quyền **Notifications** → chọn Allow để nhận thông báo trận đấu.

## Cấu trúc
- `Models.swift` — model trận đấu + decode JSON.
- `API.swift` — client TheSportsDB.
- `Store.swift` — refresh 30s + diff snapshot để bắn notification.
- `Badge.swift` — async image + cache.
- `ContentView.swift` — UI một màn hình.
- `App.swift` — entry point SwiftUI.
# world-cup-live
# world-cup-live
# world-cup-live
