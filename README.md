# 踩點趣（Flutter 版）

收藏餐廳、咖啡店與景點的口袋名單 App：一份 Flutter 程式碼，
Android 與 iOS 都能用。繁體中文介面、雷達深青綠主題、大圓角卡片。
一開始是空清單、沒有範例資料，收藏存在手機本機，重開 App 還在。
換手機或裝到另一支手機前，可用「備份／還原」把收藏搬過去（見功能清單）。

## 功能

- **清單檢視**：收藏總間數；分類篩選（全部／美食／咖啡／景點／其他）、
  地區下拉（依收藏地區自動產生）、關鍵字搜尋（店名／地址／備註／來源）、
  收集來源篩選（網路收集／未註明／依類型／依名稱）、
  到訪篩選（全部／已到訪／未到訪）；
  「用我的位置找附近」照距離由近到遠排序，卡片顯示距離。
- **收藏卡片**：店名、分類標籤、地址、營業時間、收集來源註明；
  有電話顯示「打電話」，「在 Google Maps 查看」，
  可展開「詳細資訊」（地區、電話、座標、備註、原始介紹連結），可編輯／刪除；
  尚無座標時清單上方會提示並提供「補齊座標」按鈕。
- **到訪次數**：每間收藏記錄到訪次數與最近到訪日期。清單卡片顯示
  「未到訪」或「已到訪 X 次・最近日期」，按「到訪打卡」次數 +1 並更新日期；
  誤按可在卡片選單「到訪次數減 1／歸零」修正，新增／編輯表單也能調整次數。
  舊收藏自動視為 0 次。收藏地圖圖標右上角數字徽章是到訪次數，
  未到訪圖標半透明（附圖例）；點圖標小卡可直接打卡。
  清單與收藏地圖都有到訪篩選（全部／已到訪／未到訪）。
- **新增／編輯／刪除**：整頁表單、上方取消／儲存；欄位含店名（必填）、
  分類、地區、地址、座標（緯度／經度，可手動輸入修正，或貼上
  「22.62, 120.31」按「拆入欄位」自動拆分；留白表示未定位）、
  電話、營業時間、到訪次數、備註、來源連結、來源名稱、來源類型。
  有地址沒座標時儲存會自動依地址定位寫入座標欄位；定位不到會提示，
  可回去手動填座標或先儲存之後再補，不猜座標。表單內也可按「依地址重新定位」。
- **Google 地圖連結匯入**：表單上方貼分享連結（連店名文字一起貼也可以），
  自動填入店名、地區、地址與座標（連結含座標時寫入緯度／經度欄位，
  沒有座標時儲存依地址自動補）；已處理 iPhone 分享連結把
  「郵遞區號＋地址＋店名」黏成一串的情況，會拆開填入正確欄位。
  非 Google 地圖連結會提醒。電話、營業時間、分類無法從連結可靠取得，
  會留白請你確認補上，不捏造。
- **收藏地圖**：看全部收藏的分布。先填搜尋條件（範圍全國／縣市／地區，
  縣市與地區選項依收藏的地區欄位自動產生，拆不出縣市的歸「其他」；
  分類全部／美食／咖啡／景點／其他；到訪全部／已到訪／未到訪），
  改條件時地圖不跳動，按「確認套用」後控制區收合成上方精簡列、
  地圖放大佔滿畫面並自動縮放涵蓋篩選結果（單間置中放大）；
  精簡列顯示條件摘要與精簡圖例，點「修改條件」可重新展開填寫，
  右側有放大／縮小按鈕。每間收藏用依分類區分的可愛圓形圖標定位
  （美食餐具、咖啡咖啡杯、景點相機、其他星星，附圖例），
  點圖標顯示小卡（店名、分類、地址與座標一起顯示、營業時間、收集來源），
  可按「在 Google Maps 查看」或編輯，點地圖空白處關閉小卡。
  開啟收藏地圖時會自動批次補齊無座標收藏的座標（查詢階梯：完整地址 →
  簡化地址 → 店名＋地址 → 店名＋縣市地區，結果做合理性檢查，
  縣市對不上或只是地區中心點不採信，避免亂標；舊版定位失敗的
  收藏升版後會自動用新方法再試一次）。無座標清單逐間可按
  「用店名定位」或編輯手動填座標；有座標但被目前條件篩掉時，
  地圖上方會提示另有幾間被篩掉
  （單次上限 20 間，有進度提示；成功寫回本機，失敗記錄時間不每次重查），
  補到後地圖直接標示；清單、收藏地圖精簡列與無座標清單都有「補齊座標」
  按鈕可手動重試。無地址也無座標者會提示編輯補地址或手動填座標，
  失敗者列出可編輯手動處理。
- **雷達地圖**：與清單切換；中心用目前位置或輸入地址／地名指定
  （找不到明說、不猜座標），最近用過的中心變快捷按鈕，點選標示
  「目前中心」並重新置中；範圍 100 公尺／500 公尺／1／3／5／10 公里，
  範圍圈＋同心內圈、編號標記，下方清單照距離排序並標出最近，
  點標記與點清單互相對照；篩選在雷達模式一樣有效；
  無座標收藏不上地圖並提示數量；座標補齊後雷達距離排序與範圍標示同樣受益。
  地圖用 OpenStreetMap，不需 API key。
- **備份／還原收藏**：收藏只存在手機本機，換手機、解除安裝重裝或裝到
  另一支手機前，先在首頁上方按「備份／還原」→「複製備份文字」，
  把整份收藏（含座標、到訪次數、收集來源與最近雷達中心）複製成一段文字，
  貼到備忘錄、LINE Keep 或存成檔案保存（不需帳號、不上傳，
  備份不含 Gemini API key）。還原時貼上備份文字（可按「從剪貼簿貼上」），
  先「檢查備份文字」看預覽（備份日期、可還原間數、跳過的無效／重複筆數、
  合併預計新增幾間），再選「合併加入」（保留目前收藏，重複自動略過）
  或「取代目前收藏」（會跳二次確認，確定後目前收藏全部換成備份內容）。
  貼錯或損壞的文字會明說錯誤，不會更動目前收藏，也不會默默覆蓋。
- **網路匯入**：預設免申請、免填 key，直接用公開搜尋收集；
  依縣市／地區、分類、來源類型（網頁/部落格、Facebook、Instagram、YouTube）、
  指定網紅／網站／YouTuber 名稱（可手動輸入，或按「從名單選」從內建 52 個台灣美食/景點分享來源名單挑選，可搜尋並依類型/擅長分類篩選，選了自動填名稱並勾來源類型）與關鍵字收集公開介紹；
  結果先進候選清單（可篩選），勾選後才加入收藏，每間註明收集來源與原始連結，
  自動去重，加入收藏時有地址沒座標會依地址定位寫入座標欄位
  （有進度提示；定位不到或沒地址會明說尚無座標，可之後補齊或手動填）。「AI 精準收集（選填）」可選填 Gemini API key 改用 AI 收集，見下方。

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
flutter test     # 地址拆分、距離、網路匯入解析／地點性篩選、收藏地圖範圍、到訪次數、座標查詢階梯、底部安全區、備份／還原的單元測試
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
    place_repository.dart       收藏狀態管理（新增／編輯／刪除／去重／套用備份）
    backup_service.dart         備份文字編碼／驗證／合併去重（純邏輯）
    storage_service.dart        本機儲存（shared_preferences）
    location_service.dart       目前位置與權限處理（geolocator）
    geocoding_service.dart      地址→座標（OpenStreetMap Nominatim，含快取）
    coordinate_backfill_service.dart 既有收藏批次補座標（上限／進度／失敗不重查）
    maps_import_service.dart    Google 地圖連結解析與店名／地址拆分
    web_import_service.dart     網路匯入（免申請公開搜尋；選填 Gemini key 用 AI 收集）
  screens/
    home_screen.dart            首頁（清單／收藏地圖／雷達／網路匯入切換、篩選）
    collection_map_screen.dart  收藏地圖（全國／縣市／地區分布、分類圖標）
    place_form_screen.dart      新增／編輯表單（含 Google 地圖匯入）
    radar_screen.dart           雷達地圖（flutter_map + OpenStreetMap）
    web_import_screen.dart      網路匯入介面與候選清單
    backup_screen.dart          備份／還原收藏（複製備份文字、貼上預覽、合併／取代）
  widgets/
    place_card.dart             收藏卡片
    coordinate_backfill_button.dart 手動「補齊座標」按鈕
    filter_bar.dart             篩選列（清單與雷達共用）
  utils/
    distance.dart               距離計算與雷達範圍
    taiwan_address.dart         台灣地址／店名拆分、地區推導
    region_scope.dart           地區拆分（縣市／鄉鎮市區）與收藏地圖範圍篩選
    coordinates.dart            座標解析（貼上拆分）與範圍驗證
android/                        Android 設定（定位／網路權限、撥號查詢）
ios/                            iOS 設定（定位權限說明）
test/                           單元測試
```

主要套件（版本見 `pubspec.yaml`）：flutter_map、latlong2、geolocator、
shared_preferences、url_launcher、http。

## 網路匯入：免申請就能收集（API key 選填）

### 免申請模式（預設，不用做任何設定）

打開 App 下方「網路匯入」分頁，選縣市（可不限）、地區、分類、來源類型，
填指定網紅／網站／YouTuber 名稱（填了就只收他介紹的；不知道名字可按名稱欄旁「從名單選」，從內建名單挑）與關鍵字，
直接按「開始收集」。App 會用公開搜尋（Brave、DuckDuckGo、Bing、Mojeek，
單一來源被擋或結果全不符自動換下一個）找公開介紹，約需 10 到 60 秒。
完整條件找不到或不足時，會自動放寬條件重試（拿掉分類詞、
只用名稱＋關鍵字、只用名稱＋縣市、只用指定名稱），並在畫面說明放寬了什麼；
搜尋先用原條件、再加單一地點詞（如「食記」）找店家評論與景點介紹；候選保留有明確地點的資料（有地址、明確地點訊號、指定來源的店家文章，或彙整頁展開的單店文章），標題明顯是新聞、活動公告、優惠券、徵才、菜單價格表等不是地點的結果會被丟棄；嚴格篩選後若全被丟光，會自動放寬地點條件重試一次並在畫面說明。搜尋結果若是彙整／分類頁，會開啟該頁把裡面的單店文章展開成候選。
結果先進候選清單，可依分類／來源類型／地區／關鍵字篩選，
勾選後按「加入勾選的 N 間到收藏」才會加入，每間註明收集來源
（類型＋名稱）與原始介紹連結，已收藏過的自動去重。

品質限制（誠實說明）：免申請模式是直接解析搜尋結果，結果可能比較粗——
偶爾抓到清單文章而非單店（彙整頁會展開成裡面的單店文章）、
地址可能抓不到而留白、店名是文章標題整理而成。勾選前請看一下候選內容，
加入前建議點原始連結確認。Facebook／Instagram 只用搜尋結果中公開可見的
標題與摘要，不會開啟需登入的頁面，找不到會明說，不會硬湊或編造。

### AI 精準收集（選填）：填 Gemini API key，AI 幫你讀文章整理店家

想要結果更完整，可以在網路匯入頁下方展開「AI 精準收集（選填）」，
貼上你自己的 Gemini API key，之後收集會改用 Gemini API 的
Google Search grounding。申請方式：到 <https://aistudio.google.com>
用 Google 帳號登入，點「Get API key」→「Create API key」，
複製產生的 key 貼進 App。key 只存在這支手機本機
（shared_preferences），不會寫進程式碼、不會上傳到 GitHub，
也不要把 key 分享給別人。清除 key 就回到免申請模式。

額度注意：Gemini 有免費層與每分鐘／每日上限；Google 搜尋（grounding）
每月有免費搜尋額度，但部分帳號需先為專案啟用計費搜尋才會開通，
若一直出現額度錯誤請到 Google AI Studio 查看。進階使用者仍可自架後端：
以 `--dart-define=WEB_IMPORT_ENDPOINT=...` 打包時改用後端收集。

## 其他注意事項

- 地理編碼使用 OpenStreetMap Nominatim（免 key），請遵守其使用政策：
  不要大量高頻查詢；用量大時請改用自己的後端代理或其他服務。
- 地圖圖磚來自 OpenStreetMap，App 內已標示出處。
- 收藏資料只存在手機本機（shared_preferences），解除安裝會一併刪除；
  換手機前請先用「備份／還原」複製備份文字保存，到新手機貼上還原。
  需要自動雲端同步或多人共用清單，要再串接後端資料庫。
- App 名稱與圖示：Android 在 `AndroidManifest.xml` 的 `android:label`
  與 `res/drawable/ic_launcher.xml`；iOS 在 `Info.plist` 的
  `CFBundleDisplayName`，圖示請在 Xcode 的 AppIcon 資產目錄放入。


## Google 地圖連結匯入（1.2.5）

支援 maps.app.goo.gl、share.google、google.com/maps 等分享連結；短連結會跟隨轉址並讀取頁面資訊補店名/地址/座標，分享文字裡的店名地址也會一起解析，連結中間被空格斷開會自動還原。抓不到資料時會明確提示手動補法，不會空白填入。
