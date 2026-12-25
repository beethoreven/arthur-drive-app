# 中文

## arthur-drive-app — 阿舍雲端硬碟 App

阿舍雲的正式 App：Android、Windows、Mac 一套程式（Flutter）。能做的事跟網頁一樣：用 Google 帳號登入、首頁列出看得到的東西、瀏覽、上傳（檔案、整個資料夾、可以接續、在背景繼續）、下載（存到指定的位置、可以接續）、預覽圖片／PDF／文字、播放音樂、新增資料夾、改名、移動、刪除，也能打開公開與不公開連結。在手機上點阿舍雲的網址會直接打開 App 的那個位置。這份文件分成兩個獨立的部分，請依需求閱讀：

- **[專案報告](#專案報告)**：架構、登入、背景傳輸、點網址開 App、更新、沒有簽章的代價、已知限制。
- **[架設 SOP](#架設-sop)**：建置環境、Google 登入用戶端、Android 簽章金鑰與網址驗證、建置與發布。

這兩部分刻意分開，不要交叉閱讀；報告是背景知識，SOP 是操作手冊。

---

## 專案報告

### 架構

```
App（Flutter）
 ├─ arthur_drive（同一層的 arthur-drive-dart）：UserClient、傳輸佇列、規則
 ├─ Google 登入：Android 用系統的 Credential Manager，Windows／Mac 用系統瀏覽器
 └─ 平台：Android 前景服務（傳輸時）、Windows／Mac 系統匣（關視窗時還在傳）
        │  HTTPS（跟網頁走同一條：裝置 → Tailscale Funnel → 阿舍雲服務的公開入口）
        ▼
阿舍雲服務（/web/v1）
```

App 不直接碰雲端資料夾，全部經過服務的公開入口，權限、空間上限、活動紀錄都跟網頁一樣由服務決定。服務照 App 送的 User-Agent（`ArthurDriveApp/<版本> (<Android|Windows|macOS> …)`）在活動紀錄標出「App・Android」等。

### 檔案結構

| 位置 | 內容 |
| --- | --- |
| `lib/main.dart` | 起點：語系、主題，照狀態切換畫面，Android 收點進來的網址。 |
| `lib/app_state.dart` | 登入狀態、首頁的清單、經由連結、傳輸佇列。 |
| `lib/config.dart` | 公開入口與網頁的網址、桌面版的 Google 用戶端、User-Agent。 |
| `lib/screens/` | 登入、首頁、檔案清單、預覽、傳輸、帳號。 |
| `lib/services/google_login.dart` | 拿 Google 的 ID 憑證（手機與桌面兩套）。 |
| `lib/services/background.dart` | Android 的前景服務、Windows／Mac 的系統匣。 |
| `lib/services/files.dart` | 選檔案與資料夾、下載的位置、打開下載好的檔案（Android 的安裝檔不直接打開：檔案可能是別人放的，而這個 App 為了更新自己通常已經被允許安裝應用程式）。 |
| `lib/services/updates.dart` | 讀網頁上的 `version.json` 檢查新版。 |
| `lib/services/installer.dart`、`lib/widgets/update_download.dart` | 更新時自己下載安裝檔、比對 SHA-256、打開安裝檔。 |
| `lib/services/thumbnails.dart` | 大圖示模式的縮圖（同時最多 4 個請求、記憶體裡最多 200 張）。 |
| `packaging/windows/` | Windows 安裝檔（Inno Setup）。 |
| `tool/make_icons.ps1` | 產生各平台的圖示。 |

### 登入

服務驗證 Google 的 ID 憑證時，看憑證的 `aud`（發給哪個用戶端）。

- **Android**：用 Credential Manager（`google_sign_in`），`serverClientId` 填網頁的用戶端 ID，拿到的憑證 `aud` 就是網頁的 ID，服務不用多設定。Google Cloud 另外要建一個 Android 類型的用戶端（套件名稱＋簽章憑證的 SHA-1），Google 用它確認是這個 App 在要。
- **Windows／Mac**：系統瀏覽器打開 Google 登入，登入完導回 App 在 `127.0.0.1` 開的暫時埠（loopback），用 PKCE 換到憑證。用的是「桌面應用程式」類型的用戶端，`aud` 是它的 ID，所以要加進阿舍雲管理「設定」頁的「App 用的 Google 用戶端 ID」。桌面用戶端的 client secret 依 Google 的說明本來就不算秘密，建置時帶進程式。

換到阿舍雲自己的登入憑證後，存在系統的安全儲存區（Android Keystore、Windows DPAPI、Mac 鑰匙圈），之後不用再登入；憑證失效時自動重新登入一次。

### 上傳、下載與背景

上傳與下載都放進傳輸佇列（存成檔案，App 關掉再打開會接著做），斷掉後從斷的地方接續（細節見 arthur-drive-dart 的 README）。

- **Android**：有東西在傳時開一個前景服務（通知列顯示「正在傳輸 N 個檔案」），App 切到背景也繼續；傳完就關。
- **Windows／Mac**：按視窗的 X 不會結束 App，只把視窗收起來（Windows 留在系統匣、Mac 留在 Dock），傳輸照常繼續；要結束在 Windows 系統匣的圖示按右鍵「結束阿舍雲端硬碟」，Mac 用選單或 ⌘Q。

下載在 Android 存到「下載／阿舍雲」，在 Windows／Mac 存到「下載」資料夾，可以在帳號頁換。

清單可以切換成大圖示（工具列的按鈕，會記住）：圖片顯示服務縮好的縮圖，只在捲到那一格時才要，其他檔案用圖示；搜尋結果維持清單。批次選取（桌面 Ctrl／Shift＋點、手機長按）之後可以下載：選到的資料夾連裡面的東西一起下載、保留結構；本機已經有同名的只在最上層加「 (2)」。Windows 先問存到哪個資料夾；Android 存到「下載／阿舍雲」；Mac 存到「下載項目」（沙盒裡自己選的資料夾，App 重開後就沒有權限寫）。上傳一個資料夾、批次下載時，同一批的請求帶同一個批次識別，阿舍雲的活動紀錄只記一筆。

### 點網址開 App（只有手機）

在手機上點 `https://arthur-drive.github.io/arthur-drive-web/#…` 的網址時，有裝 App 就開 App 並打開那個位置，沒裝就照舊開瀏覽器。

- Android 用 App Links：`AndroidManifest.xml` 的 intent filter 比對主機與路徑開頭；比對時不看 `#`，App 收到網址後自己讀 `#` 後面（跟網頁 `route.js` 同一套）。
- Android 12 起，網址一定要驗證過才會交給 App：網域根目錄的 `/.well-known/assetlinks.json` 要列出 App 的套件名稱與簽章憑證的 SHA-256。網頁是 GitHub Pages 的專案頁，根目錄放不了，所以在組織底下另開 `arthur-drive.github.io` repo 只放這個檔案（Jekyll 預設略過點開頭的資料夾，要在 `_config.yml` 寫 `include: [.well-known]`）。
- 桌面版不做。

### 更新

App 打開時讀網頁上的 `version.json`（一開始就照 `android`、`windows`、`macos` 分開寫），有新版就提示下載。各平台有 `sha256`（安裝檔的 SHA-256，64 個小寫十六進位）而且網址是這個 repo 的 GitHub Release 時，App 自己把安裝檔下載到暫存資料夾（Android 是 App 自己的快取），顯示進度、可以取消，算出的 SHA-256 跟公布的相符才打開：Android 交給系統安裝（要 `REQUEST_INSTALL_PACKAGES`，第一次會請使用者允許「安裝不明應用程式」），Windows 執行安裝程式後 App 自己結束，Mac 用 `open` 掛上 dmg。不符就不打開、刪掉檔案，提供網站下載頁的按鈕；沒有 `sha256`（舊的網頁）就照舊交給瀏覽器下載。真正擋住舊版的是阿舍雲管理設定的「App 的最低版本」：服務在 `ping` 帶這個版本，其他請求對比它舊的 App 回 426；App 看到就換成整頁的「需要更新」（不能返回，只能按「下載新版」，跟上面一樣下載 `version.json` 這個平台的安裝檔，查不到就打開網站的下載頁）。停在這一頁時，回到前景和每 5 分鐘（只在前景）會再問一次 `ping` 的最低版本：擁有者把它降下來了，就自己回到原本的畫面，傳輸佇列接著傳。1.0.0 以前的 App 看不懂 426，要讓它們更新還是靠 `version.json` 的 `min`。沒有簽章的 App 不能自己在背景更新。安裝檔放在這個 repo 的 GitHub Release，檔名帶版本號，網頁的下載頁連到 `releases/download/v<版本>/<檔名>`。

### 沒有簽章的代價

- **Windows**：會跳 SmartScreen，要按「其他資訊」→「仍要執行」。
- **Mac**：每一版都要到「隱私權與安全性」按「強制打開」。沒有簽章時新式的鑰匙圈不能用，所以登入憑證存在舊式的鑰匙圈（`usesDataProtectionKeychain: false`）；每次更新簽章不同，可能會再問一次能不能讀鑰匙圈。
- **Android**：從網頁裝要允許瀏覽器「安裝不明應用程式」。簽章金鑰一定要另外備份：弄丟就不能再發新版給已經裝的人。

### 參考的他人經驗

- Android 用伺服器用戶端 ID 拿 ID 憑證、後端驗證 `aud`：[Google：Authenticate with a backend server](https://developers.google.com/identity/sign-in/android/backend-auth)。
- 桌面程式用 loopback＋PKCE，client secret 不算秘密：[Google：OAuth 2.0 for Mobile & Desktop Apps](https://developers.google.com/accounts/docs/OAuth2InstalledApp)、[Loopback 仍支援桌面程式](https://developers.google.com/identity/protocols/oauth2/resources/loopback-migration)。
- App Links 與 `assetlinks.json`：[Android：Configure assetlinks](https://developer.android.com/training/app-links/configure-assetlinks)；GitHub Pages 的 Jekyll 要 include 點開頭的資料夾：[Chrome 文件](https://developer.chrome.com/docs/android/trusted-web-activity/android-for-web-devs)、[mozilla/notes#1192](https://github.com/mozilla/notes/issues/1192)。
- 續傳上傳照 [tus 1.0](https://tus.io/protocols/resumable-upload)。

### 已知限制

- Android 上只能選檔案上傳，不能選整個資料夾（系統給的是內容網址，不是真的路徑）；Windows／Mac 可以。
- Android 的背景傳輸用前景服務（dataSync），還沒改用 Android 14 的「使用者發起的資料傳輸」（UIDT）。把 App 從最近使用的清單滑掉時傳輸會停，下次打開 App 接著傳。
- 不能離線瀏覽，也不做同步資料夾。
- 點網址開 App 在 LINE 等 App 內建的瀏覽器裡可能不生效（它們不一定把網址交給系統）。
- iPhone 版還沒有。

---

# 架設 SOP / Setup Guide

## Part A. 環境需求

- Flutter 3.50.2（`.fvmrc` 釘的版本，用 [FVM](https://fvm.app/) 裝：`fvm install`，之後的指令都寫 `fvm flutter …`）。版本原則：用最新的 stable，但要是 Intel Mac 還能建的版本。
- 同一層要有 `arthur-drive-dart`（`pubspec.yaml` 用路徑引用）：從外層的 meta repo 一起 clone（`git clone --recurse-submodules`）。
- Windows 版：Visual Studio 2022 的「使用 C++ 的桌面開發」、Inno Setup 6。
- Android 版：Android SDK（含 cmdline-tools、接受授權）、JDK 17 以上（25、27 都試過；用 `flutter config --jdk-dir` 指定）。Flutter 3.47 帶的 Gradle 9.3 配 JDK 26 以上會在 JdkImageTransform（jlink）出錯，3.50 帶的 Gradle 9.5 沒有這個問題。
- Mac 版：只能在 Mac 上建，要 Xcode。

## Part B. Google 登入用戶端

在 Google Cloud 主控台（跟網頁同一個專案）→ Google Auth Platform →「用戶端」：

1. **Android**：類型選 Android，套件名稱 `io.github.arthur_drive.arthur_drive_app`，SHA-1 填正式版簽章金鑰的指紋（Part C 的 `keytool` 會印出來）。這個用戶端的 ID 不用填到任何地方。
2. **桌面**：類型選「桌面應用程式」。記下用戶端 ID 與 client secret：建置 Windows／Mac 版時用 `DESKTOP_CLIENT_ID`、`DESKTOP_CLIENT_SECRET` 帶進去；用戶端 ID 另外填進阿舍雲管理 →「設定」→「App 用的 Google 用戶端 ID」，按「儲存」。

## Part C. Android 簽章金鑰與網址驗證

金鑰與密碼放在專案資料夾外面：家目錄的 `Keys\arthur-drive\`（Mac 是 `~/Keys/arthur-drive/`）。在專案裡工作的程式與 AI 助手讀不到，也不會跟著專案被複製或打包。建置時依序找：環境變數 `ARTHUR_DRIVE_KEY_PROPERTIES` 指的檔案 → `Keys\arthur-drive\key.properties` → `android\key.properties`（舊的位置，還能用）。

1. 產生金鑰（只做一次，**一定要另外備份金鑰檔與密碼**）：

   ```powershell
   mkdir $HOME\Keys\arthur-drive
   keytool -genkeypair -v -keystore $HOME\Keys\arthur-drive\arthur-drive-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias arthur-drive
   keytool -list -v -keystore $HOME\Keys\arthur-drive\arthur-drive-release.jks -alias arthur-drive
   ```

   第二行印出 SHA-1（填 Part B）與 SHA-256（填下面的 `assetlinks.json`）。

2. 在同一個資料夾建 `key.properties`。`storeFile` 可以寫絕對路徑、`~/` 開頭，或只寫檔名（相對於 `key.properties` 所在的資料夾）：

   ```properties
   storeFile=arthur-drive-release.jks
   storePassword=<密碼>
   keyAlias=arthur-drive
   keyPassword=<密碼>
   ```

3. `arthur-drive.github.io` repo 的 `.well-known/assetlinks.json` 填 SHA-256，推上去並開 Pages。
4. 裝好 App 後確認驗證通過：

   ```powershell
   adb shell pm verify-app-links --re-verify io.github.arthur_drive.arthur_drive_app
   adb shell pm get-app-links io.github.arthur_drive.arthur_drive_app
   ```

   `arthur-drive.github.io` 顯示 `verified` 才算好。

## Part D. 建置

圖示改了的話先重新產生：`powershell -NoProfile -ExecutionPolicy Bypass -File tool\make_icons.ps1`。版本號跟阿舍雲管理一致：改 `pubspec.yaml` 的 `version`（例如 `0.3.3+2`，`+` 後面每版加一），也要改網頁的 `version.json`。

- **Android**：

  ```powershell
  fvm flutter build apk --release
  ```

  產出 `build\app\outputs\flutter-apk\app-release.apk`，發布時改名 `ArthurDrive-App-<版本>.apk`。

- **Windows**：

  ```powershell
  $env:DESKTOP_CLIENT_ID = "<桌面用戶端 ID>"
  $env:DESKTOP_CLIENT_SECRET = "<client secret>"
  packaging\windows\build_installer.bat
  ```

  產出 `packaging\windows\dist\ArthurDrive-App-Setup-<版本>.exe`（版本取自 `pubspec.yaml`，去掉 `+` 後面的建置編號）。

- **Mac**（在 Mac 上）：

  ```bash
  export DESKTOP_CLIENT_ID="<桌面用戶端 ID>"
  export DESKTOP_CLIENT_SECRET="<client secret>"
  packaging/macos/build_dmg.sh
  ```

  產出 `packaging/macos/dist/ArthurDrive-App-<版本>.dmg`（版本取自 `pubspec.yaml`，去掉 `+` 後面的建置編號）。DMG 裡有「阿舍雲端硬碟.app」、「應用程式」捷徑、安裝說明與「解除安裝.command」。

  不想每次 export 的話，把兩個值存進登入鑰匙圈（執行後照提示貼上），之後沒設環境變數時 `build_dmg.sh` 會自己去讀；第一次讀時 macOS 會問要不要允許：

  ```bash
  security add-generic-password -a "$USER" -s arthur-drive-desktop-client-id -w
  security add-generic-password -a "$USER" -s arthur-drive-desktop-client-secret -w
  ```

## Part E. 發布

1. 在這個 repo 建 GitHub Release（標籤 `v<版本>`），附上帶版本號的 `ArthurDrive-App-<版本>.apk`、`ArthurDrive-App-Setup-<版本>.exe`、`ArthurDrive-App-<版本>.dmg`（APK 建出來的檔名沒有版本號，上傳前改名）。Release 說明列出每個安裝檔的 SHA-256（PowerShell `Get-FileHash <檔案>`、Mac `shasum -a 256 <檔案>`），下載的人可以核對。
2. 更新網頁的 `download.html` 與 `version.json`：下載網址改成 `releases/download/v<版本>/<檔名>`，`version.json` 各平台的 `version`、`sha256`（安裝檔的 SHA-256，例如 `shasum -a 256 <檔名>`）也改（服務的 API 有不相容的改動時一併提高 `min`），推上網頁的 repo。
3. 在手機與電腦各裝一次新版，確認登入、瀏覽、上傳、下載。
4. 要讓舊版不能再用時，新版上了 Release 之後，到阿舍雲管理的設定把「App 的最低版本」改成新版的版本號。

---

# English

## arthur-drive-app — The Arthur Drive App

The official arthur-drive app: one Flutter program for Android, Windows and Mac. It does what the web page does: sign in with a Google account, list what you can see on the home screen, browse, upload (files, whole folders, resumable, continuing in the background), download (to a folder you choose, resumable), preview images, PDFs and text, play music, create folders, rename, move, delete, and open public and sign-in links. On a phone, tapping an arthur-drive URL opens that place in the app. This document has two independent parts:

- **[Project Report](#project-report)**: architecture, sign-in, background transfers, opening URLs in the app, updates, the cost of being unsigned, known limitations.
- **[Setup Guide](#setup-guide)**: build environment, Google sign-in clients, the Android signing key and link verification, building and releasing.

The two parts are deliberately separate; the report is background, the guide is a manual.

---

## Project Report

### Architecture

```
App (Flutter)
 ├─ arthur_drive (arthur-drive-dart, next to this folder): UserClient, transfer queue, rules
 ├─ Google sign-in: the system Credential Manager on Android, the system browser on Windows/Mac
 └─ Platform: an Android foreground service (while transferring), a Windows/Mac tray icon (when the window closes mid-transfer)
        │  HTTPS (the same path as the web page: device → Tailscale Funnel → the service's public entrance)
        ▼
arthur-drive service (/web/v1)
```

The app never touches the cloud folder directly. Everything goes through the service's public entrance, so permissions, quotas and the activity log are decided by the service exactly as for the web page. From the app's User-Agent (`ArthurDriveApp/<version> (<Android|Windows|macOS> …)`) the service marks activity as "App · Android" and so on.

### Files

| Location | Contents |
| --- | --- |
| `lib/main.dart` | Entry point: locale, theme, switching screens by state, receiving tapped URLs on Android. |
| `lib/app_state.dart` | Sign-in state, the home list, link access, the transfer queue. |
| `lib/config.dart` | Public entrance and web page URLs, the desktop Google client, the User-Agent. |
| `lib/screens/` | Sign-in, home, file list, preview, transfers, account. |
| `lib/services/google_login.dart` | Getting a Google ID token (one way on phones, another on desktop). |
| `lib/services/background.dart` | The Android foreground service, the Windows/Mac tray icon. |
| `lib/services/files.dart` | Picking files and folders, download locations, opening downloaded files (Android installers are not opened directly: the file may have been put there by someone else, and this app is usually allowed to install apps so that it can update itself). |
| `lib/services/updates.dart` | Checking for a new version via `version.json` on the web page. |
| `lib/services/thumbnails.dart` | Thumbnails for the large-icon view (at most 4 requests at a time, at most 200 kept in memory). |
| `packaging/windows/` | Windows installer (Inno Setup). |
| `tool/make_icons.ps1` | Generates the icons for every platform. |

### Sign-in

The service checks a Google ID token's `aud` (the client it was issued to).

- **Android**: Credential Manager (`google_sign_in`) with `serverClientId` set to the web client ID, so the token's `aud` is the web client and the service needs no extra setting. Google Cloud also needs an Android client (package name plus the signing certificate's SHA-1), which Google uses to confirm that this app is asking.
- **Windows/Mac**: the system browser opens Google sign-in, which redirects to a temporary port the app opens on `127.0.0.1` (loopback), and the app exchanges the code using PKCE. This uses a "Desktop app" client whose ID is the `aud`, so it must be added to the manager's Settings page under "Google client IDs for apps". Per Google, a desktop client's secret is not secret; it is built into the program.

The arthur-drive session token is kept in the system's secure storage (Android Keystore, Windows DPAPI, Mac keychain), so you stay signed in; if it expires the app signs in again once by itself.

### Uploads, downloads and the background

Uploads and downloads go into the transfer queue (saved to a file, so work continues after the app restarts) and resume where they stopped (see the arthur-drive-dart README).

- **Android**: while anything is transferring, a foreground service runs (the notification shows "Transferring N files"), so transfers continue in the background; it stops when they are done.
- **Windows/Mac**: closing the window with X does not quit the app; it only hides the window (to the tray on Windows, the Dock on Mac) and transfers carry on. To quit, right-click the Windows tray icon and choose 「結束阿舍雲端硬碟」 (quit), or use the menu or ⌘Q on Mac.

Downloads go to "Download/阿舍雲" on Android and the Downloads folder on Windows/Mac; the account screen can change it.

The list can switch to large icons (a toolbar button, remembered): images show thumbnails made by the service, fetched only when their tile is on screen, other files show icons; search results stay a list. After selecting several items (Ctrl/Shift-click on desktop, long press on phones) you can download them: selected folders come with everything inside, keeping their structure, and a name already taken locally gets " (2)" at the top level only. Windows asks which folder to save to; Android saves to "Download/阿舍雲"; Mac saves to Downloads (in the sandbox a folder you pick is no longer writable after the app restarts). When uploading a folder or downloading a batch, the requests of one batch carry the same batch id, so arthur-drive's activity log records it once.

### Opening URLs in the app (phones only)

Tapping a `https://arthur-drive.github.io/arthur-drive-web/#…` URL on a phone opens that place in the app if it is installed, or the browser otherwise.

- Android uses App Links: the intent filter in `AndroidManifest.xml` matches the host and path prefix. Matching ignores `#`; the app reads the part after `#` itself (the same way as the web page's `route.js`).
- From Android 12, a URL is handed to the app only once verified: `/.well-known/assetlinks.json` at the domain root must list the package name and the signing certificate's SHA-256. The web page is a GitHub Pages project site, which cannot serve the domain root, so a separate `arthur-drive.github.io` repo under the organisation holds only that file (Jekyll skips dot-folders unless `_config.yml` says `include: [.well-known]`).
- Desktop does not do this.

### Updates

When it opens, the app reads `version.json` on the web page (split by `android`, `windows`, `macos` from the start) and, if there is a newer version, offers to download it. When the platform entry has `sha256` (the installer's SHA-256, 64 lowercase hex digits) and the URL is this repo's GitHub Releases, the app downloads the installer itself into a temporary folder (on Android its own cache), showing progress with a Cancel button, and opens it only if the SHA-256 matches: Android hands it to the system installer (needs `REQUEST_INSTALL_PACKAGES`; the first time the user is asked to allow installing unknown apps), Windows runs the installer and the app quits itself, the Mac mounts the dmg with `open`. On a mismatch nothing is opened, the file is deleted and a button opens the web download page; without `sha256` (an older web page) the browser downloads it as before. What actually blocks old versions is the manager's "minimum app version" setting: the service includes it in `ping` and answers other requests from older apps with 426, and the app then switches to a full-page "update required" screen (no going back; its only button downloads this platform's installer from `version.json` as above, or opens the web download page if that cannot be read). While on that screen the app asks `ping` for the minimum version again whenever it comes to the foreground and every 5 minutes in the foreground: if the owner lowered it, the app goes back to where it was and the transfer queue resumes. Apps from 1.0.0 and earlier do not understand 426, so `min` in `version.json` is still what prompts them. An unsigned app cannot update itself in the background. Installers are on this repo's GitHub Releases with the version in their names, and the download page links to `releases/download/v<version>/<name>`.

### The cost of being unsigned

- **Windows**: SmartScreen appears; choose "More info" → "Run anyway".
- **Mac**: every version needs "Open Anyway" in Privacy & Security. Without a signature the data protection keychain is unavailable, so the session token is kept in the legacy keychain (`usesDataProtectionKeychain: false`); because each update is signed differently, macOS may ask again whether the app may read the keychain.
- **Android**: installing from the web needs the browser to be allowed to "install unknown apps". Back up the signing key: if it is lost, no new version can be shipped to existing installs.

### Prior art consulted

- Getting an ID token with a server client ID on Android and checking `aud` on the backend: [Google: Authenticate with a backend server](https://developers.google.com/identity/sign-in/android/backend-auth).
- Desktop apps use loopback plus PKCE, and the client secret is not secret: [Google: OAuth 2.0 for Mobile & Desktop Apps](https://developers.google.com/accounts/docs/OAuth2InstalledApp), [Loopback remains supported for desktop apps](https://developers.google.com/identity/protocols/oauth2/resources/loopback-migration).
- App Links and `assetlinks.json`: [Android: Configure assetlinks](https://developer.android.com/training/app-links/configure-assetlinks); including dot-folders with Jekyll on GitHub Pages: [Chrome docs](https://developer.chrome.com/docs/android/trusted-web-activity/android-for-web-devs), [mozilla/notes#1192](https://github.com/mozilla/notes/issues/1192).
- Resumable uploads follow [tus 1.0](https://tus.io/protocols/resumable-upload).

### Known limitations

- On Android you can upload files but not whole folders (the system hands over content URIs, not real paths); Windows and Mac can.
- Android background transfers use a foreground service (dataSync), not yet Android 14's user-initiated data transfer (UIDT). Swiping the app away from recents stops transfers; they continue the next time the app opens.
- No offline browsing and no sync folders.
- Opening URLs in the app may not work from in-app browsers such as LINE's (they do not always hand URLs to the system).
- No iPhone version yet.

---

## Setup Guide

### Part A. Requirements

- Flutter 3.50.2 (pinned in `.fvmrc`; install with [FVM](https://fvm.app/) via `fvm install`, then run commands as `fvm flutter …`). Version policy: the latest stable that still builds on Intel Macs.
- `arthur-drive-dart` next to this folder (`pubspec.yaml` refers to it by path): clone the outer meta repo with `git clone --recurse-submodules`.
- Windows: Visual Studio 2022 "Desktop development with C++", Inno Setup 6.
- Android: the Android SDK (with cmdline-tools and licenses accepted), JDK 17 or later (25 and 27 tested; set with `flutter config --jdk-dir`). The Gradle 9.3 bundled with Flutter 3.47 fails in JdkImageTransform (jlink) with JDK 26 and later; the Gradle 9.5 bundled with 3.50 does not.
- Mac: builds only on a Mac, with Xcode.

### Part B. Google sign-in clients

In the Google Cloud console (the same project as the web page) → Google Auth Platform → Clients:

1. **Android**: type Android, package name `io.github.arthur_drive.arthur_drive_app`, SHA-1 of the release signing key (printed by `keytool` in Part C). This client's ID goes nowhere.
2. **Desktop**: type "Desktop app". Note the client ID and secret: pass them as `DESKTOP_CLIENT_ID` and `DESKTOP_CLIENT_SECRET` when building for Windows/Mac, and add the client ID in the manager → Settings → "Google client IDs for apps", then Save.

### Part C. Android signing key and link verification

The key and its passwords live outside the project folder, in `Keys\arthur-drive\` under your home folder (`~/Keys/arthur-drive/` on a Mac), where programs and AI assistants working inside the project cannot read them and where they are never copied or packaged with it. The build looks, in order, for the file named by the `ARTHUR_DRIVE_KEY_PROPERTIES` environment variable, then `Keys\arthur-drive\key.properties`, then `android\key.properties` (the old location, still accepted).

1. Create the key (once; **back up the key file and passwords separately**):

   ```powershell
   mkdir $HOME\Keys\arthur-drive
   keytool -genkeypair -v -keystore $HOME\Keys\arthur-drive\arthur-drive-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias arthur-drive
   keytool -list -v -keystore $HOME\Keys\arthur-drive\arthur-drive-release.jks -alias arthur-drive
   ```

   The second command prints the SHA-1 (for Part B) and SHA-256 (for `assetlinks.json` below).

2. Create `key.properties` in the same folder. `storeFile` may be an absolute path, start with `~/`, or be just the file name (relative to the folder holding `key.properties`):

   ```properties
   storeFile=arthur-drive-release.jks
   storePassword=<password>
   keyAlias=arthur-drive
   keyPassword=<password>
   ```

3. Put the SHA-256 in `.well-known/assetlinks.json` of the `arthur-drive.github.io` repo, push it and enable Pages.
4. After installing the app, check verification:

   ```powershell
   adb shell pm verify-app-links --re-verify io.github.arthur_drive.arthur_drive_app
   adb shell pm get-app-links io.github.arthur_drive.arthur_drive_app
   ```

   It is done when `arthur-drive.github.io` shows `verified`.

### Part D. Building

If the icon changed, regenerate it first: `powershell -NoProfile -ExecutionPolicy Bypass -File tool\make_icons.ps1`. The version matches the manager's: set `version` in `pubspec.yaml` (for example `0.3.3+2`; add one to the number after `+` every release) and update the web page's `version.json`.

- **Android**:

  ```powershell
  fvm flutter build apk --release
  ```

  Produces `build\app\outputs\flutter-apk\app-release.apk`; rename it `ArthurDrive-App-<version>.apk` for release.

- **Windows**:

  ```powershell
  $env:DESKTOP_CLIENT_ID = "<desktop client ID>"
  $env:DESKTOP_CLIENT_SECRET = "<client secret>"
  packaging\windows\build_installer.bat
  ```

  Produces `packaging\windows\dist\ArthurDrive-App-Setup-<version>.exe` (the version comes from `pubspec.yaml`, without the build number after `+`).

- **Mac** (on a Mac):

  ```bash
  export DESKTOP_CLIENT_ID="<desktop client ID>"
  export DESKTOP_CLIENT_SECRET="<client secret>"
  packaging/macos/build_dmg.sh
  ```

  Produces `packaging/macos/dist/ArthurDrive-App-<version>.dmg` (the version comes from `pubspec.yaml`, without the build number after `+`), containing 阿舍雲端硬碟.app, an Applications shortcut, install notes and an uninstaller (解除安裝.command).

  To avoid exporting them every time, store both values in the login keychain (paste each when prompted); when the environment variables are not set, `build_dmg.sh` reads them from there. macOS asks for permission the first time:

  ```bash
  security add-generic-password -a "$USER" -s arthur-drive-desktop-client-id -w
  security add-generic-password -a "$USER" -s arthur-drive-desktop-client-secret -w
  ```

### Part E. Releasing

1. Create a GitHub Release in this repo (tag `v<version>`) with the versioned `ArthurDrive-App-<version>.apk`, `ArthurDrive-App-Setup-<version>.exe` and `ArthurDrive-App-<version>.dmg` attached (the APK is built without the version in its name: rename it before uploading). List each installer's SHA-256 in the release notes (PowerShell `Get-FileHash <file>`, Mac `shasum -a 256 <file>`) so downloaders can check it.
2. Update `download.html` and `version.json` on the web page: point the download links to `releases/download/v<version>/<name>` and set each platform's `version` and `sha256` (the installer's SHA-256, for example `shasum -a 256 <name>`) in `version.json` ( raise `min` too when the service API changes incompatibly) and push the web repo.
3. Install the new version on a phone and a computer and check sign-in, browsing, upload and download.
4. To stop old versions from working, once the new version is on Releases set "App 的最低版本" (minimum app version) in the manager's settings to the new version.
