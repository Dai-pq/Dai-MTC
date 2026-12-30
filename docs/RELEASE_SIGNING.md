# Hướng dẫn tạo khóa ký Release Android & cấu hình GitHub Secrets

> **Nguyên tắc bảo mật:** Tuyệt đối **không commit** file `.jks`, `.keystore`, `android/key.properties` hay mật khẩu lên Git. File `.gitignore` đã chặn sẵn các tệp này.

## 1. Tạo keystore cục bộ bằng `keytool` (JDK 17+)

Chạy lệnh sau trên máy cá nhân (lưu file ở thư mục an toàn bên ngoài repo, ví dụ `%USERPROFILE%\keys\`):

```powershell
keytool -genkey -v `
  -keystore "$env:USERPROFILE\keys\open-novel-ai-release.jks" `
  -keyalg RSA -keysize 2048 -validity 10000 `
  -alias open_novel_ai
```

Sau khi tạo xong, chuyển keystore sang chuỗi Base64 để đưa vào GitHub Secrets:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$env:USERPROFILE\keys\open-novel-ai-release.jks")) | Set-Clipboard
```

*(Chuỗi Base64 đã nằm trong Clipboard; hãy sao lưu file `.jks` và mật khẩu vào trình quản lý mật khẩu của bạn — mất khóa sẽ không thể cài đè bản cập nhật trên Android.)*

## 2. Tên 4 GitHub Secrets cần cấu hình

Vào **GitHub Repository → Settings → Secrets and variables → Actions → New repository secret**, thêm 4 biến:

| Tên Secret | Giá trị |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | Chuỗi Base64 của file `.jks` vừa tạo ở bước 1 |
| `ANDROID_KEYSTORE_PASSWORD` | Mật khẩu keystore (`storePassword`) |
| `ANDROID_KEY_ALIAS` | Alias của khóa (ví dụ `open_novel_ai`) |
| `ANDROID_KEY_PASSWORD` | Mật khẩu key (`keyPassword`) |

## 3. Cách CI sử dụng khóa ký & phát hành GitHub Release
- Nếu đã cấu hình đủ 4 Secrets trên: `ci.yml` tự động giải mã keystore tạm trong runner, ghi `android/key.properties` tạm và ký `OpenNovelAI-android-universal.apk` + `OpenNovelAI-android-arm64-v8a.apk` bằng khóa release.
- Nếu chưa cấu hình Secrets: `ci.yml` tự động fallback sang khóa debug (kèm cảnh báo) để vẫn build và smoke test được.
- Khi đẩy tag `v*` (ví dụ `v0.1.0-beta` hoặc `v0.1.0`), job `publish_release` trong `ci.yml` tự động tạo **GitHub Release** đính kèm:
  - `OpenNovelAI-android-arm64-v8a.apk`
  - `OpenNovelAI-android-universal.apk`
  - `OpenNovelAI-windows-x64.zip`
  - `SHA256SUMS.txt`

## 4. Phát hành tag
Chỉ gắn và push tag sau khi hoàn tất điều kiện của giai đoạn tương ứng, CI xanh 100% và bạn xác nhận smoke test thực tế đạt yêu cầu:

```powershell
git tag v0.1.0-beta
git push origin v0.1.0-beta
```
