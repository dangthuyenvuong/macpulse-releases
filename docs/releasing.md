# Phát hành và tự cập nhật

## App cập nhật thế nào

- Dùng [Sparkle](https://sparkle-project.org). Feed là `appcast.xml` đính kèm bản mới nhất trên
  `github.com/dangthuyenvuong/macpulse-releases` (repo công khai, chỉ chứa bản phát hành).
- App kiểm tra khi mở và mỗi 1 giờ; menu **MacPulse → Kiểm tra cập nhật…** kiểm tra ngay.
- Mọi bản (vá, nhỏ, lớn) đều tự tải.
  - Tải xong trong 30 giây đầu sau khi mở: cài ngay và tự mở lại.
  - Muộn hơn: hiện thông báo có nút **Bỏ qua** và **Cập nhật**. Bỏ qua thì bản mới được cài khi
    thoát app; thanh bên vẫn giữ nút xanh để cài ngay.
- Khởi động lại đi qua hộp xác nhận thoát như bình thường (terminal đang chạy lệnh, file chưa lưu),
  và trạng thái được khôi phục.
- Bản tải phải có chữ ký EdDSA khớp khoá công khai nhúng trong app; sai thì không cài.
- Bản `make run` / `make bundle` không có feed nên **không tự cập nhật**.

## Chuẩn bị (một lần)

1. **Chứng chỉ Developer ID**: Xcode → Settings → Accounts → team "Dang Thuyen Vuong" →
   Manage Certificates → **+** → *Developer ID Application*.
2. **Thông tin notarize** (lưu vào Keychain; sẽ hỏi app-specific password tạo ở
   [account.apple.com](https://account.apple.com)):

   ```bash
   xcrun notarytool store-credentials macpulse --apple-id YOUR_APPLE_ID --team-id 2Y59K5QL79
   ```

3. **Khoá ký bản cập nhật**:

   ```bash
   make update-key
   ```

   Khoá riêng nằm trong Keychain, khoá công khai ghi vào `Support/update-public-key.txt`.
   Sao lưu khoá riêng ra nơi an toàn, ngoài thư mục dự án:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account macpulse -x ~/macpulse-update-key
   ```

4. **Repo phát hành**:

   ```bash
   gh repo create dangthuyenvuong/macpulse-releases --public --add-readme
   ```

## Phát hành một phiên bản

```bash
make release VERSION=0.2.0 NOTES=notes.md
```

`NOTES` (markdown, không bắt buộc) hiện trong hộp thoại cập nhật. Lệnh này build bản release
universal, ký Developer ID, notarize, staple, đóng zip, tạo appcast có chữ ký rồi tạo GitHub
Release `v0.2.0`. Nó từ chối đăng nếu bản đó đã có, cũ hơn bản đang đăng, hoặc chưa ký Developer ID.

Chạy thử mà không đăng gì (kết quả ở `dist/release/`):

```bash
PUBLISH=0 make release VERSION=0.2.0
```

## Cài lần đầu

Tải `MacPulse-x.y.z.zip` từ trang Releases, giải nén và **kéo vào `/Applications`** trước khi mở.
App chạy từ Downloads không tự cập nhật được.
