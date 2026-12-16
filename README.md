# 美食景點雷達（Flutter 版）

收藏餐廳、咖啡店與景點的口袋名單 App：一份 Flutter 程式碼，
Android 與 iOS 都能用。繁體中文介面、雷達深青綠主題、大圓角卡片。
一開始是空清單、沒有範例資料，收藏存在手機本機，重開 App 還在。

## 功能

- **清單檢視**：收藏總間數；分類篩選（全部／美食／咖啡／景點／其他）、
  地區下拉（依收藏地區自動產生）、關鍵字搜尋（店名／地址／備註／來源）、
  收集來源篩選（網路收集／未註明／依類型／依名稱）；
  「用我的位置找附近」照距離由近到遠排序，卡片顯示距離。
- **收藏卡片**：店名、分類標籤、地址、營業時間、收集來源註明；
  有電話顯示「打電話」，「在 Google Maps 查看」，
  可展開「詳細資訊」（地區、電話、備註、原始介紹連結），可編輯／刪除。
- **新增／編輯／刪除**：整頁表單、上方取消／儲存；欄位含店名（必填）、
  分類、地區、地址、電話、營業時間、備註、來源連結、來源名稱、來源類型。
  填地址會自動定位座標，定位不到留白不猜，表單內可按「重新定位」。
- **Google 地圖連結匯入**：表單上方貼分享連結（連店名文字一起貼也可以），
  自動填入店名、地區、地址與座標；已處理 iPhone 分享連結把
  「郵遞區號＋地址＋店名」黏成一串的情況，會拆開填入正確欄位。
  非 Google 地圖連結會提醒。電話、營業時間、分類無法從連結可靠取得，
  會留白請你確認補上，不捏造。
- **雷達地圖**：與清單切換；中心用目前位置或輸入地址／地名指定
  （找不到明說、不猜座標），最近用過的中心變快捷按鈕，點選標示
  「目前中心」並重新置中；範圍 100 公尺／500 公尺／1／3／5／10 公里，
  範圍圈＋同心內圈、編號標記，下方清單照距離排序並標出最近，
  點標記與點清單互相對照；篩選在雷達模式一樣有效；
  無座標收藏不上地圖並提示數量。地圖用 OpenStreetMap，不需 API key。
- **網路匯入**：介面與資料模型完整（見下方限制說明）。

## 安裝與執行

### 1. 安裝 Flutter

到 <https://docs.flutter.dev/get-started/install> 依你的系統安裝 Flutter SDK，
裝好後執行 `flutter doctor`，依提示補齊 Android Studio（Android）或
Xcode（iOS，僅 macOS）。

### 2. 取得套件

```bash
cd mei-shi-jing-dian-lei-da-flutter
flutter pub get
```

### 3. 連手機執行

- Android：手機開啟「開發人員選項 → USB 偵錯」，用 USB 連電腦，
  `flutter devices` 確認看得到手機後執行 `flutter run`。
- iOS（需 macOS + Xcode）：iPhone 連上 Mac，第一次需在 Xcode 登入
  Apple ID 並信任開發者憑證，然後 `flutter run`。

> 平台鷹架已補齊（Gradle wrapper、完整 Xcode 專案檔都在），
> 解壓後 `flutter pub get` 就能跑，不用再執行 `flutter create`。
> `android/app/src/main/AndroidManifest.xml` 已含定位／網路權限，
> `ios/Runner/Info.plist` 已含 `NSLocationWhenInUseUsageDescription`。
>
> 已用 Flutter 3.50.3 驗證：`flutter analyze` 無錯誤
> （只有新版 Flutter 對 `material.dart` 與下拉選單 `value` 的
> deprecation info，不影響編譯），`flutter test` 4 個測試全過。
> APK／真機（地圖圖磚、定位權限、短連結解析）尚未實際打包驗證。

### 4. 打包

Android APK（可直接傳給別人安裝）：

```bash
flutter build apk --release
# 產出：build/app/outputs/flutter-apk/app-release.apk
```

上架 Google Play 用 AAB：`flutter build appbundle --release`。
目前 release 簽名用 debug 金鑰（`android/app/build.gradle.kts`），
正式上架前請換成自己的簽名設定。

iOS：需 macOS + Xcode 與 Apple Developer 帳號，
`flutter build ios --release` 後用 Xcode Archive 上架 TestFlight／App Store；
只裝自己手機可用 `flutter run --release`（免費 Apple ID 簽名約 7 天有效）。

### 5. 測試

```bash
flutter test     # 地址拆分與距離工具的單元測試
flutter analyze  # 靜態檢查
```

## 專案結構

```text
lib/
  main.dart                     App 入口、主題套用
  theme/app_theme.dart          雷達深青綠主題（淺色／深色）
  models/
    place.dart                  收藏與雷達中心資料模型
    web_import.dart             網路匯入請求／候選模型
  data/taiwan_regions.dart      台灣縣市與鄉鎮市區
  services/
    place_repository.dart       收藏狀態管理（新增／編輯／刪除／去重）
    storage_service.dart        本機儲存（shared_preferences）
    location_service.dart       目前位置與權限處理（geolocator）
    geocoding_service.dart      地址→座標（OpenStreetMap Nominatim）
    maps_import_service.dart    Google 地圖連結解析與店名／地址拆分
    web_import_service.dart     網路匯入 service 介面與後端串接
  screens/
    home_screen.dart            首頁（清單／雷達／網路匯入切換、篩選）
    place_form_screen.dart      新增／編輯表單（含 Google 地圖匯入）
    radar_screen.dart           雷達地圖（flutter_map + OpenStreetMap）
    web_import_screen.dart      網路匯入介面與候選清單
  widgets/
    place_card.dart             收藏卡片
    filter_bar.dart             篩選列（清單與雷達共用）
  utils/
    distance.dart               距離計算與雷達範圍
    taiwan_address.dart         台灣地址／店名拆分、地區推導
android/                        Android 設定（定位／網路權限、撥號查詢）
ios/                            iOS 設定（定位權限說明）
test/                           單元測試
```

主要套件（版本見 `pubspec.yaml`）：flutter_map、latlong2、geolocator、
shared_preferences、url_launcher、http。

## 網路匯入的限制與串接（重要）

Space 版的「網路匯入」靠的是背景 AI 搜尋任務：搜尋並打開公開文章，
整理成候選清單。**手機 App 內無法直接複製這個能力**，也不能在 App 裡
偷抓 Facebook／Instagram（登入牆與平台條款）。所以本專案把網路匯入
做到「介面＋資料模型＋可串接的 service 介面」：

- 未設定後端時，按「開始收集」會明確告知尚未串接，不會假裝有收集到資料。
- 要真正收集，請部署一個後端服務（或使用搜尋 API），介面規格：
  - 請求：`POST` JSON，欄位為 `county`、`district`、`category`、
    `sourceTypes`（網頁/部落格、Facebook、Instagram、YouTube）、
    `creatorName`（指定網紅／網站／YouTuber 名稱）、`keyword`、`count`。
  - 回應：`{"candidates": [...]}`，每筆含 `name`、`category`、`county`、
    `district`、`address`、`phone`、`hours`、`notes`、`sourceType`、
    `sourceName`、`sourceUrl`、`latitude`、`longitude`。
  - 後端應只收集公開內容，查不到就回空清單，不要捏造店家。
- 串接方式（執行或打包時傳入，不用改程式碼）：

```bash
flutter run \
  --dart-define=WEB_IMPORT_ENDPOINT=https://你的後端/collect \
  --dart-define=WEB_IMPORT_API_KEY=你的金鑰
```

串接後，候選清單的篩選（分類／來源類型／鄉鎮市區／關鍵字）、勾選加入、
來源註明、自動去重與加入前定位都已實作，可直接使用。
指定名稱時 App 會再比對來源名稱，不符的剔除，避免混入其他人的推薦。

## 其他注意事項

- 地理編碼使用 OpenStreetMap Nominatim（免 key），請遵守其使用政策：
  不要大量高頻查詢；用量大時請改用自己的後端代理或其他服務。
- 地圖圖磚來自 OpenStreetMap，App 內已標示出處。
- 收藏資料只存在手機本機（shared_preferences），解除安裝會一併刪除；
  需要雲端同步或多人共用清單，要再串接後端資料庫。
- App 名稱與圖示：Android 在 `AndroidManifest.xml` 的 `android:label`
  與 `res/drawable/ic_launcher.xml`；iOS 在 `Info.plist` 的
  `CFBundleDisplayName`，圖示請在 Xcode 的 AppIcon 資產目錄放入。
