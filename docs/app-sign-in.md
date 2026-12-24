# Đăng nhập Google qua trình duyệt: phần website của bạn cần thêm

Áp dụng cho website **của bạn** được thêm vào rail và bật “Đăng nhập Google qua trình duyệt”.
Website phải dùng luồng OAuth *authorization code* với `state` và `redirect_uri` trên cùng domain (nên kèm PKCE).
Backend không cần sửa.

## Cần thêm

Trong trang `redirect_uri` (ví dụ `google-callback.html`), **trước** đoạn kiểm tra `window.opener`:

```js
// Đăng nhập được mở từ MacPulse: chuyển kết quả về app.
if ((params.get('state') || '').indexOf('macpulse.') === 0) {
  window.location.replace('macpulse://auth' + window.location.search)
  return
}
```

Trong đó `params` là `new URLSearchParams(window.location.search)`.

## Luồng

1. Trang trong webview mở Google như bình thường (popup hoặc chuyển trang).
2. App chặn lại, mở trình duyệt với `state` được thêm tiền tố `macpulse.`.
3. Google trả về trang callback trong trình duyệt, trang này chuyển tiếp tới `macpulse://auth?code=…&state=…`.
4. App bỏ tiền tố và mở trang callback đó trong webview. Website kiểm tra `state` và đổi `code` như mọi khi.

`code_verifier` (PKCE) không rời webview, nên `code` không dùng được ở nơi khác.
Website vẫn phải kiểm tra `state` khớp với giá trị nó đã tạo.
