# M3U8 下載器（Android / Flutter）

貼上 m3u8 網址即可下載的 Android App。

## 取得 APK
1. 推送到 `main` 後，GitHub Actions 會自動打包。
2. 到 repo 的 **Releases** 頁面，用手機下載 `M3U8-Downloader.apk` 並安裝（需允許「安裝未知應用程式」）。
3. 也可在 **Actions → Build APK → Artifacts** 下載。

## 版本紀錄
- **v1.7**：支援貼上 Rapidgator 網址（內建瀏覽器完成免費下載流程，系統 DownloadManager 背景下載）
- **v1.6**：LJ 相容版桌面名稱改為「M3U8 下載器」
- **v1.5**：外部 App 連動（通用 intent 接收、LJ 相容版 APK、接收紀錄）
- **v1.4**：TS 自動轉 MP4（MediaExtractor + MediaMuxer 重新封裝），修正快轉灰畫面；新增輸出格式設定
- **v1.3**：背景下載（前景服務 + 通知進度），鎖屏 / 切 App / 滑掉 App 都會繼續下載
- **v1.2**：App 內自動檢查 GitHub 更新（repo 需為 Public）
- **v1.1**：新增儲存資料夾選擇、淺色/深色/跟隨系統主題；改用固定簽章金鑰，之後可直接覆蓋安裝更新（從 v1.0 升級需先解除安裝一次）
- **v1.0**：初版

版本規則：每次改版 minor +0.1（v1.1 → v1.2 …），在 `pubspec.yaml` 的 `version` 調整，Release tag 會自動跟著變。

## 功能
- 貼上網址，或從瀏覽器「分享」文字網址到本 App；剪貼簿有 m3u8 時自動帶入
- 自動解析 master playlist，可選畫質
- 6 條並行下載、失敗自動重試
- 支援 AES-128 加密（金鑰可直接取得時）、fMP4（輸出 `.mp4`）、`EXT-X-BYTERANGE`
- 可設定 Referer / Cookie 等標頭
- 儲存位置可在「設定」選擇任意資料夾，預設 `Download/M3U8/`
- 主題可選跟隨系統 / 淺色 / 深色

## Rapidgator 免費下載
1. 貼上（或分享）`rapidgator.net` / `rg.to` 檔案網址，按「解析並下載」。
2. 在內建瀏覽器選擇免費下載，自行等待倒數並完成 CAPTCHA，點下載按鈕。
3. App 交給系統 DownloadManager 下載到 `Download/M3U8/`（不套用設定裡的自訂資料夾）。

App 不繞過 Rapidgator 的等待時間、CAPTCHA、速度或流量限制；免費下載連結通常不支援續傳，中斷後需重新取得。

## 輸出格式
- 一般 TS 串流：預設自動轉成 `.mp4`（不重新編碼）；可在設定改為保留 `.ts`；轉檔失敗自動改存 `.ts`
- fMP4 串流：輸出 `.mp4`

## 限制
- 不支援 DRM（Widevine / FairPlay / SAMPLE-AES）
- 不支援直播（無 `#EXT-X-ENDLIST`）
- 背景下載靠前景服務維持，重開機或在系統設定「強制停止」會中斷；Android 15+ 的 dataSync 前景服務有系統時間上限（約每 24 小時累計 6 小時）
- 請只下載你有權取得的內容

## 本機建置（選用）
```bash
flutter create --platforms=android --org com.gary --project-name m3u8_downloader --no-pub /tmp/scaffold
cp -r /tmp/scaffold/android android
cp android_overlay/AndroidManifest.xml android/app/src/main/AndroidManifest.xml
cp android_overlay/*.kt android/app/src/main/kotlin/com/gary/m3u8_downloader/
flutter pub get && flutter build apk --release
```
