# Thiết kế: tiện ích (extension) và chợ tiện ích, bản đầu

Trạng thái: chưa có code.

## 1. Mục tiêu và giới hạn

- Team viết tiện ích ở repo riêng, người dùng cài trong app, không cần build lại MacPulse.
- Chưa mở thì không tốn gì đáng kể: lúc khởi động chỉ đọc manifest của tiện ích đã cài.
- Chỉ cài được từ chợ của team.

Chưa làm: tiện ích của người ngoài, tiện ích chạy nền, tiện ích thêm vào màn hình có sẵn
(menu, cột trái của Dự án), tự động cập nhật, đánh giá và lượt cài.

## 2. Hình dạng một tiện ích

Một tiện ích là một màn hình web (HTML/JS/CSS) mở trong `WKWebView`, có một icon trên rail.

```
manifest.json
index.html
icon.png        128×128
assets/…
```

```json
{
  "id": "vn.spacedev.json-tools",
  "name": "JSON",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "Định dạng và so sánh JSON",
  "permissions": {
    "files": true,
    "http": ["api.example.com"],
    "commands": ["git"],
    "stats": true,
    "notify": true
  }
}
```

- `id`: chữ thường, số, `.` và `-`, tối đa 64 ký tự, không bắt đầu bằng `.`. Nó được dùng làm
  tên thư mục và host của URL nên phải kiểm tra trước mọi việc khác.
- `version`: `x.y.z`.
- `apiVersion`: app không hỗ trợ số này thì không cho cài và báo cần cập nhật MacPulse.
- `permissions`: bỏ trống là không có quyền gì ngoài giao diện và lưu dữ liệu của chính nó.

## 3. Chợ

Một repo công khai, đề xuất `dangthuyenvuong/macpulse-extensions`:

- `index.json`: danh sách tiện ích.
- `index.json.sig`: chữ ký Ed25519 của `index.json`.
- Mỗi gói `.zip` là một file đính kèm của GitHub release.

```json
{
  "serial": 12,
  "extensions": [
    {
      "id": "vn.spacedev.json-tools",
      "name": "JSON",
      "description": "Định dạng và so sánh JSON",
      "version": "1.0.0",
      "apiVersion": 1,
      "permissions": { "files": true },
      "url": "https://github.com/…/json-tools-1.0.0.zip",
      "sha256": "…",
      "size": 48213,
      "revoked": false
    }
  ]
}
```

Repo mã nguồn của từng tiện ích có thể để riêng tư, nhưng gói zip trong chợ thì ai cũng tải
được. Không đưa khóa hay mật khẩu vào gói.

### Phát hành

Một script trong repo chợ: đóng gói thư mục tiện ích, kiểm tra manifest, tính `sha256`, tạo
release, sửa `index.json`, tăng `serial`, ký. Khóa riêng nằm trong Keychain của máy phát hành,
không nằm trong repo nào. Khóa này **khác** khóa cập nhật app. Khóa công khai nằm ở
`Support/extension-public-key.txt` và được đóng vào app.

### Kiểm duyệt

Chỉ người giữ khóa ký mới đưa được tiện ích lên chợ, nên kiểm duyệt là: review pull request ở
repo tiện ích, rồi người đó chạy script phát hành. Không có quy trình duyệt trong app.

### Phía app kiểm tra

1. Chữ ký của `index.json` đúng với khóa công khai trong app (`CryptoKit`, có sẵn).
2. `serial` không nhỏ hơn lần đã thấy, để không bị đưa lại bản cũ.
3. Gói tải về đúng `sha256` và `size`, chỉ qua https, tối đa 20 MB.
4. Giải nén bằng `/usr/bin/ditto` vào thư mục tạm; từ chối nếu có symlink hoặc quá 100 MB.
5. `id`, `version`, `permissions` trong manifest khớp với `index.json`.

Đạt hết mới chuyển vào thư mục cài. Lỗi ở bước nào thì xóa thư mục tạm, bản đang dùng giữ nguyên.

## 4. Cài, cập nhật, gỡ

```
~/Library/Application Support/MacPulse/extensions/
  installed.json          id, phiên bản, quyền đã đồng ý, serial đã thấy
  packages/<id>/          nội dung gói đang dùng
  data/<id>/storage.json  dữ liệu của tiện ích
```

- Cài: hộp thoại liệt kê quyền bằng tiếng Việt, người dùng bấm đồng ý. Nếu có `commands` thì
  ghi rõ: "Tiện ích này chạy được lệnh trên máy bạn, tương đương toàn quyền".
- Cập nhật: bấm nút. Quyền mới nhiều hơn quyền cũ thì hỏi lại.
- Gỡ: chuyển gói vào Thùng rác, hỏi có xóa luôn dữ liệu không.
- Thu hồi (`revoked: true`): tắt tiện ích và báo lý do. Khi có tiện ích đã cài, app tải
  `index.json` mỗi ngày một lần, sau khi khởi động một lúc, và khi mở màn hình chợ. Không có
  tiện ích nào thì không gọi mạng.

## 5. Chạy tiện ích

- File được phục vụ qua `WKURLSchemeHandler` với địa chỉ `mpext://<id>/…`, chỉ đọc trong
  `packages/<id>/`.
- Mỗi trang trả về kèm CSP `default-src 'self'; connect-src 'none'`, và mọi điều hướng ra
  ngoài `mpext://<id>/` bị hủy. Muốn ra mạng phải đi qua `mp.http`.
- `WKWebsiteDataStore.nonPersistent()`. Dữ liệu cần giữ thì dùng `mp.storage`.
- Webview chỉ tạo khi bấm vào icon. Ẩn quá 10 phút thì hủy; lệnh đang chạy của nó bị dừng.

## 6. Cầu nối `mp`

App chèn sẵn đối tượng `mp`; mọi hàm trả về Promise. Bên dưới là một
`WKScriptMessageHandlerWithReply`. App **kiểm tra quyền ở phía Swift** cho từng lời gọi, và chỉ
nhận lời gọi từ khung chính của đúng `mpext://<id>`.

| Hàm | Quyền | Ghi chú |
|---|---|---|
| `mp.storage.get/set/remove` | luôn có | Tối đa 1 MB. |
| `mp.clipboard.write` | luôn có | Chỉ ghi, không đọc. |
| `mp.files.pickFolder()` | `files` | Người dùng chọn; trả về mã thư mục, không phải quyền cả máy. |
| `mp.files.list/read/write` | `files` | Đường dẫn tương đối trong thư mục đã chọn; giải symlink xong vẫn phải nằm trong đó. Đọc ghi tối đa 10 MB. |
| `mp.http.fetch` | `http` | Chỉ https, chỉ các host trong manifest, chuyển hướng ra host khác bị chặn. |
| `mp.exec.run(program, args, folder)` | `commands` | Chỉ chương trình đã khai, không qua shell, có thời hạn, giới hạn đầu ra. |
| `mp.stats.cpu/memory` | `stats` | Số liệu từ `MacPulseCore`. |
| `mp.notify` | `notify` | |

Danh sách `commands` là để người dùng biết tiện ích làm gì, **không phải hàng rào an toàn**:
những chương trình như `git` hay `node` chạy được lệnh khác. Chấp nhận được vì chỉ team viết và
gói phải có chữ ký.

API chỉ được thêm, không đổi nghĩa hàm cũ. Thay đổi phá tương thích thì tăng `apiVersion`.

## 7. Thay đổi trong app

| Nơi | Việc |
|---|---|
| `MacPulseCore/Extensions/` (mới) | manifest, index, kiểm chữ ký, cài và gỡ, kiểm quyền, giới hạn đường dẫn. Có test. |
| `Features/Extensions/` (mới) | model, webview, cầu nối, màn hình chợ. |
| `Shell/SidebarView.swift` | `RailSelection.extension(id)`, icon trên rail, "Chợ tiện ích" trong menu "+". |
| `Shell/RootView.swift` | thêm nhánh hiển thị. |
| `MacPulseCore/State/AppState.swift` | dùng lại `section` để nhớ tiện ích đang mở. |
| `Support/`, `Makefile` | đóng khóa công khai vào app. |

Hook DEBUG: `MACPULSE_EXTENSIONS_DIR` (thư mục cài tạm khi thử), `MACPULSE_EXTENSION_DEV=<thư
mục>` (chạy tiện ích đang viết, không cần chữ ký), `MACPULSE_EXTENSIONS_INDEX` (chợ thử, kèm
khóa thử). Chỉ có trong bản DEBUG, nên bản phát hành chỉ cài được từ chợ.

## 8. Thứ tự làm

1. **Chạy được tiện ích từ thư mục** (`MACPULSE_EXTENSION_DEV`): manifest, scheme, rail,
   `mp.storage`, `mp.clipboard`. Kèm một tiện ích mẫu và CSS giống giao diện app.
2. **Chợ:** index, chữ ký, cài, cập nhật, gỡ, thu hồi, script phát hành.
3. **Quyền còn lại:** `files`, `http`, `stats`, `notify`, rồi `commands` cuối cùng.

Đợt 1 và 2 đủ để phát hành tiện ích đầu tiên nếu nó chỉ cần giao diện và lưu dữ liệu.
