/// App 的狀態：登入、看得到的空間、經由連結、傳輸佇列、離線。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'config.dart';
import 'services/background.dart';
import 'services/download_notices.dart';
import 'services/google_login.dart';
import 'services/media_scan.dart';
import 'services/thumbnails.dart';
import 'services/updates.dart';
import 'services/uploads.dart';
import 'widgets/common.dart';

enum Phase {
  /// 剛打開，正在連線。
  starting,

  /// 要登入（沒登入過、登入失效，或不公開的連結）。
  locked,

  /// 可以用了。
  ready,

  /// 連不上阿舍雲（還沒進到畫面時）。
  offline,

  /// 其他問題（連結失效、沒有權限、公開入口關閉）：[AppState.problem] 寫原因。
  problem,

  /// 這個 App 的版本低於服務設的最低版本：只能下載新版（[AppState.requiredVersion] 是最低版本）。
  updateRequired,
}

class AppState extends ChangeNotifier {
  AppState();

  static const _storage = FlutterSecureStorage(
    // Mac 沒有正式簽章時，新式的鑰匙圈（data protection keychain）要 keychain-sharing 權限才能用，
    // 會失敗（-34018）：改用舊式的鑰匙圈。
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  static const _sessionKey = 'arthur_drive_session';
  static const _downloadKey = 'arthur_drive_download_folder';
  static const _viewKey = 'arthur_drive_view';

  late final UserClient client = UserClient(baseUrl: Uri.parse(apiBase), userAgent: userAgent);
  late TransferQueue queue;

  /// [queue] 建好了沒有：init 還在讀鑰匙圈、資料夾時，App 就可能先收到「回到前景」。
  bool get hasQueue => _hasQueue;
  bool _hasQueue = false;

  /// 上傳的批次（同名檢查、詢問、排進佇列）：不綁在畫面上。
  late final Uploads uploads = Uploads(this);

  /// 大圖示模式的縮圖（記憶體裡最多 200 張）。
  final thumbnails = ThumbnailCache();

  /// 清單用大圖示顯示（記住上次的選擇，每個資料夾都一樣）。
  bool gridView = false;

  /// 服務要求的 App 最低版本（[Phase.updateRequired] 時才有）。
  String? requiredVersion;
  ServiceInfo? info;
  Session? session;
  Me? me;

  /// 經由連結時（null＝一般登入）。
  String? linkCode;
  LinkInfo? link;
  Phase phase = Phase.starting;
  String? problem;

  /// locked 時是不是因為不公開的連結。
  bool lockedForLink = false;
  String? lockedMessage;

  /// 每次叫出登入畫面加一：做到一半的批次動作（例如批次刪除）用它知道中途登入失效過，就停下來。
  int lockCount = 0;
  Schedule? schedule;

  /// 打開時要去的位置（App Links 或分享的網址）。
  DriveRoute? pendingRoute;

  /// 桌面版下載到哪個資料夾（null＝系統的「下載」）；Android 固定是「下載／阿舍雲」。
  String? downloadDir;

  /// 最近一次連線的錯誤（畫面頂端的「不在線上」）。
  OfflineException? offline;

  /// [offline] 是「正在傳檔案時等不到回應」：橫幅改說回應太慢，不說不在線上。
  bool offlineSlow = false;

  /// 傳輸佇列裡有正在傳的下載或上傳（跟著佇列的改變更新）。
  bool transferring = false;

  /// 等不到回應、可是正在傳檔案：多半是頻寬被傳輸佔滿或連線變慢，阿舍雲本身還在。
  /// 連不上（network）、服務沒開（notArthurDrive）照樣算不在線上。
  bool slowNotOffline(Object e) => e is OfflineException && e.reason == OfflineReason.timeout && transferring;

  /// 給人看的錯誤：跟 [describeError] 一樣，只多分辨「正在傳檔案時回應太慢」。
  String describe(Object e) => slowNotOffline(e) ? slowMessage : describeError(e);

  static const slowMessage = '阿舍雲現在回應太慢（可能正在傳大檔案），稍後再試';

  List<Space> get spaces => link != null ? [link!.space] : (me?.spaces ?? const []);
  bool get isOwner => me?.isOwner ?? false;
  String? get email => link?.email ?? session?.email ?? me?.email;

  /// 排進傳輸佇列時記下的帳號：有帶登入憑證才記；經由公開連結（不帶憑證）記 null。
  String? get transferAccount => client.token == null ? null : session?.email;

  /// 目前的身分（連結＋登入的帳號）。批次動作開始時記下，中途換了（換帳號、打開別的連結、登出）就停下來。
  String get identity => '${linkCode ?? ''}\n${session?.email ?? ''}';

  Completer<void>? _reauth;

  /// 叫出重新登入時原本登入的帳號：重新登入成別的帳號時，等著的請求不重送。
  String? _reauthAccount;
  final _routes = StreamController<DriveRoute>.broadcast();

  /// 進到 ready 之後要打開的位置（畫面聽這個）。
  Stream<DriveRoute> get routes => _routes.stream;

  Future<void> init() async {
    final support = await getApplicationSupportDirectory();
    client.reauthenticate = _reauthenticate;
    client.onAppTooOld = (e) => requireUpdate(e.min);
    try {
      final saved = await _storage.read(key: _sessionKey);
      if (saved != null) session = Session.fromJson(jsonDecode(saved) as Map);
    } on Object {
      session = null;
    }
    queue = TransferQueue(
      store: File('${support.path}${Platform.pathSeparator}transfers.json'),
      // 只帶排進來時那個帳號的登入憑證：現在登入的不是它就不帶（佇列本來也不會在那時候送）。
      clientFor: (code, account) => UserClient(baseUrl: Uri.parse(apiBase), userAgent: userAgent)
        ..token = sameAccount(account, session?.email) ? session?.token : null
        ..link = code
        ..onAppTooOld = (e) => requireUpdate(e.min),
      currentAccount: () => session?.email,
      secrets: const _SecureSecrets(_storage),
      schedule: () => schedule,
      regainAccess: Platform.isMacOS ? _regainMacAccess : null,
    );
    _hasQueue = true;
    queue.changes.listen(_onTransfers);
    try {
      downloadDir = await _storage.read(key: _downloadKey);
      gridView = await _storage.read(key: _viewKey) == 'grid';
    } on Object {
      downloadDir = null;
    }
    await queue.start();
    await boot();
  }

  /// Mac 沙盒：拖進來的檔案靠拖入時存下的 security-scoped bookmark 讀；重開 App 後要用它重新取得存取權。
  /// 同一個資料夾拖進來的檔案共用一個 bookmark，只要取一次。
  final Map<String, Future<bool>> _macAccess = {};
  Future<bool> _regainMacAccess(TransferJob job) => _macAccess.putIfAbsent(job.localAccess!, () async {
        final bookmark = base64Decode(job.localAccess!);
        return DesktopDrop.instance.startAccessingSecurityScopedResource(bookmark: bookmark);
      });

  Future<void> setDownloadDir(String? path) async {
    downloadDir = path;
    if (path == null) {
      await _storage.delete(key: _downloadKey);
    } else {
      await _storage.write(key: _downloadKey, value: path);
    }
    notifyListeners();
  }

  Future<void> setGridView(bool value) async {
    gridView = value;
    notifyListeners();
    try {
      await _storage.write(key: _viewKey, value: value ? 'grid' : 'list');
    } on Object {
      // 存不了就只記這一次
    }
  }

  /// 服務說這個版本太舊（ping 的最低版本，或任何請求回 426）：換成「需要更新」，停在那裡，
  /// 直到裝了新版，或擁有者把最低版本降下來（[recheckUpdate]）。
  void requireUpdate(String? min) {
    if (phase == Phase.updateRequired) return;
    requiredVersion = min;
    phase = Phase.updateRequired;
    notifyListeners();
  }

  /// 照目前的身分（登入或連結）重新連線。
  Future<void> boot() async {
    if (phase == Phase.updateRequired) return;
    phase = Phase.starting;
    problem = null;
    notifyListeners();
    try {
      info = await client.ping();
      offline = null;
      final min = info!.minAppVersion;
      if (min != null && compareVersions(appVersion, min) < 0) {
        requireUpdate(min);
        return;
      }
      if (linkCode != null) {
        await _bootLink();
      } else {
        await _bootUser();
      }
    } on OfflineException catch (e) {
      _wentOffline(e);
      phase = Phase.offline;
    } on AppTooOld {
      // requireUpdate 已經換好畫面。
    } on ArthurDriveException catch (e) {
      _showProblem(e);
    }
    if (phase == Phase.updateRequired) return;
    if (phase == Phase.offline) {
      _scheduleOfflineRetry();
    } else {
      _stopOfflineRetry();
    }
    notifyListeners();
    if (phase == Phase.ready && pendingRoute != null) {
      final route = pendingRoute!;
      pendingRoute = null;
      scheduleMicrotask(() => _routes.add(route));
    }
  }

  // ------------------------------------------------------------ 「需要更新」時再問一次最低版本
  //
  // 擁有者可能把最低版本降下來（例如調錯了）：停在「需要更新」時，畫面每隔 [updateRecheckInterval]（只在前景）
  // 和回到前景時問一次 ping 的 min_app_version；這一版已經夠新就離開「需要更新」，佇列接著傳，重新 boot。

  static const updateRecheckInterval = Duration(minutes: 5);

  /// 回到前景時最多多久問一次（桌面版每次視窗拿到焦點都算回到前景）。
  static const updateRecheckMinGap = Duration(seconds: 30);

  bool _updateChecking = false;
  DateTime? _updateCheckedAt;

  /// 停在「需要更新」時問一次服務的最低版本，夠新了就恢復。[force]＝不管上次多久前問過（定時器用）。
  /// 連不上、出錯都留在原地，等下一次。
  Future<void> recheckUpdate({bool force = false}) async {
    if (phase != Phase.updateRequired || _updateChecking || !_foreground) return;
    final now = clock().toUtc();
    final last = _updateCheckedAt;
    if (!force && last != null && now.difference(last) < updateRecheckMinGap) return;
    _updateCheckedAt = now;
    _updateChecking = true;
    ServiceInfo fresh;
    try {
      fresh = await client.ping();
    } on Object {
      return;
    } finally {
      _updateChecking = false;
    }
    if (phase != Phase.updateRequired) return;
    final min = fresh.minAppVersion;
    if (min != null && compareVersions(appVersion, min) < 0) {
      if (min != requiredVersion) {
        requiredVersion = min;
        notifyListeners();
      }
      return;
    }
    info = fresh;
    requiredVersion = null;
    phase = Phase.starting;
    // 佇列被 426 停下來的話接著傳（之後又被回 426 會再停、再換回「需要更新」）。
    if (hasQueue) queue.resumeAfterUpdate();
    await boot();
  }

  // ------------------------------------------------------------ 離線時自己再試（跟網頁一樣）
  //
  // 阿舍雲在一台會睡覺的電腦上，連不到是常態。停在離線畫面時隔一段時間自己試一次（15 秒、30 秒、1 分、
  // 2 分，之後每 5 分鐘；下一個清醒時段開始後 45 秒一定試一次），App 在背景時不試，回到前景時到期就馬上試。
  // 只問 ping（不用登入、最便宜），連上了才重新 boot：試的時候畫面不會閃成「連線中」。

  static const offlineRetryDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];
  static const retryAfterWindowStart = Duration(seconds: 45);

  Timer? _offlineTimer;
  int _offlineAttempt = 0;
  DateTime? _offlineDue;
  bool _offlineChecking = false;
  bool _foreground = true;

  /// 現在的時間（測試換成假的時鐘）。
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// 下一次自動重試的時間（測試與畫面用；沒在等就是 null）。
  DateTime? get offlineRetryAt => _offlineDue;

  /// 第 [attempt] 次失敗後要等多久（attempt 從 0 起算）。下一個時段比退避的時間早開始時，等到它開始後 45 秒。
  static Duration offlineRetryDelay(int attempt, List<Span>? windows, DateTime now) {
    final backoff = offlineRetryDelays[attempt < offlineRetryDelays.length ? attempt : offlineRetryDelays.length - 1];
    for (final w in windows ?? const <Span>[]) {
      if (!w.start.isAfter(now)) continue;
      final untilWindow = w.start.difference(now) + retryAfterWindowStart;
      if (untilWindow < backoff) return untilWindow < offlineRetryDelays.first ? offlineRetryDelays.first : untilWindow;
      break;
    }
    return backoff;
  }

  void _scheduleOfflineRetry() {
    final now = clock().toUtc();
    final delay = offlineRetryDelay(_offlineAttempt, schedule?.windows, now);
    _offlineAttempt++;
    _offlineDue = now.add(delay);
    _offlineTimer?.cancel();
    _offlineTimer = Timer(delay, () {
      // 在背景就先不試，回到前景（setForeground）時到期了再試。
      if (_foreground) unawaited(_retryOffline());
    });
  }

  void _stopOfflineRetry() {
    _offlineTimer?.cancel();
    _offlineTimer = null;
    _offlineDue = null;
    _offlineAttempt = 0;
  }

  Future<void> _retryOffline() async {
    if (phase != Phase.offline || _offlineChecking) return;
    _offlineChecking = true;
    try {
      await client.ping();
    } on OfflineException catch (e) {
      _offlineChecking = false;
      if (phase != Phase.offline) return; // 試的途中按了「重試」並且連上了
      _wentOffline(e);
      _scheduleOfflineRetry();
      notifyListeners();
      return;
    } on Object {
      // 連上了但有別的問題（例如版本太舊）：交給 boot 照平常的方式處理。
    }
    _offlineChecking = false;
    if (phase == Phase.offline) await boot();
  }

  /// App 回到前景（true）或進到背景（false）。回到前景時，離線重試的時間已經到了就馬上試；
  /// 停在「需要更新」就再問一次最低版本。
  void setForeground(bool foreground) {
    _foreground = foreground;
    if (foreground && phase == Phase.updateRequired) unawaited(recheckUpdate());
    final due = _offlineDue;
    if (foreground && phase == Phase.offline && due != null && !clock().toUtc().isBefore(due)) {
      unawaited(_retryOffline());
    }
  }

  Future<void> _bootUser() async {
    link = null;
    client.link = null;
    client.token = session?.token;
    if (session == null) {
      _lock();
      return;
    }
    try {
      me = await client.me();
      schedule = me!.schedule;
      phase = Phase.ready;
    } on ArthurDriveException catch (e) {
      if (e.status == 401) {
        await _forgetSession();
        _lock(message: '登入已失效，請重新登入。');
        return;
      }
      rethrow;
    }
  }

  Future<void> _bootLink() async {
    me = null;
    client.link = linkCode;
    // 經由連結時先不帶登入憑證：公開的連結用不到；服務說要登入（不公開的連結）才帶上。
    client.token = null;
    try {
      try {
        link = await client.linkInfo();
      } on ArthurDriveException catch (e) {
        if (e.code != 'login_required' || session == null) rethrow;
        client.token = session!.token;
        link = await client.linkInfo();
      }
      schedule = link!.schedule;
      phase = Phase.ready;
    } on ArthurDriveException catch (e) {
      if (e.status == 401) {
        if (e.code != 'login_required') await _forgetSession();
        client.token = null;
        link = null;
        _lock(forLink: true, message: e.code == 'login_required' ? null : '登入已失效，請重新登入。');
        return;
      }
      rethrow;
    }
  }

  void _lock({bool forLink = false, String? message}) {
    if (phase == Phase.updateRequired) return;
    lockCount++;
    phase = Phase.locked;
    lockedForLink = forLink;
    lockedMessage = message;
  }

  void _showProblem(ArthurDriveException e) {
    phase = Phase.problem;
    problem = switch (e.code) {
      'link_invalid' => '這個連結不能用了：連結無效、已停用或已過期。請向分享給你的人要一個新的連結。',
      _ => e.message,
    };
  }

  void _wentOffline(OfflineException e) {
    offline = e;
    offlineSlow = slowNotOffline(e);
  }

  /// 畫面上的請求連不上時呼叫（顯示「不在線上」的橫幅）。
  void reportOffline(OfflineException e) {
    _wentOffline(e);
    notifyListeners();
  }

  void clearOffline() {
    if (offline == null) return;
    offline = null;
    notifyListeners();
  }

  // ------------------------------------------------------------ 登入

  Completer<void>? _signInCancel;

  /// 用 Google 登入。成功時回 null，失敗時回原因（取消回空字串）。
  /// 任何一步都能按「取消」：馬上回到登入畫面，晚回來的結果不套用。
  Future<String?> signIn() async {
    final cancel = _signInCancel = Completer<void>();
    try {
      return await Future.any([_signIn(cancel), cancel.future.then<String?>((_) => '')]);
    } finally {
      if (identical(_signInCancel, cancel)) _signInCancel = null;
    }
  }

  Future<String?> _signIn(Completer<void> cancel) async {
    try {
      info ??= await client.ping();
      final idToken = await googleIdToken(webClientId: info?.googleClientId);
      if (cancel.isCompleted) return '';
      client.link = linkCode;
      final s = await client.login(idToken);
      if (cancel.isCompleted) return '';
      session = s;
      await _storage.write(key: _sessionKey, value: jsonEncode(s.toJson()));
      queue.resumeAfterLogin();
      final reauth = _reauth;
      if (reauth != null && !reauth.isCompleted) {
        final before = _reauthAccount;
        if (before == null || sameAccount(before, s.email)) {
          reauth.complete();
          notifyListeners();
          return null;
        }
        // 換成了別的帳號：等著重送的請求是替原本的帳號送的，不能用新帳號送出；整個重新讀一次。
        _abandonReauth(accountChanged: true);
      }
      await boot();
      return null;
    } on LoginCancelled {
      return '';
    } on LoginProblem catch (e) {
      return e.message;
    } on ArthurDriveException catch (e) {
      // 服務拒絕（例如這個帳號沒有被分享任何東西）：登出 Google，下次才選得到別的帳號。
      await googleSignOut();
      return e.message;
    } on OfflineException catch (e) {
      return '阿舍雲現在不在線上（${e.message}），稍後再試。';
    } on Object catch (e) {
      // 其他任何錯誤都要回到登入畫面並說原因，不能讓畫面一直等。
      return '登入失敗：$e';
    }
  }

  /// 取消登入（桌面版）：等瀏覽器、換憑證、向阿舍雲登入，哪一步都停得下來。
  void cancelSignIn() {
    cancelGoogleLogin();
    final cancel = _signInCancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  Future<void> signOut() async {
    _abandonReauth();
    await client.logout();
    await _signedOut();
  }

  /// 登出所有裝置：服務確認作廢了才清掉這裡的登入；失敗就丟出錯誤，這裡維持登入。
  Future<void> signOutEverywhere() async {
    await client.logoutAll();
    _abandonReauth();
    await _signedOut();
  }

  Future<void> _signedOut() async {
    await googleSignOut();
    await _forgetSession();
    me = null;
    linkCode = null;
    link = null;
    queue.accountChanged();
    _lock();
    notifyListeners();
  }

  Future<void> _forgetSession() async {
    session = null;
    client.token = null;
    try {
      await _storage.delete(key: _sessionKey);
    } on Object {
      // 沒關係
    }
  }

  /// 請求被回 401（登入失效）：叫出登入畫面，登入後再送一次。
  /// 同時有好幾個請求被回 401 時共用同一次重新登入。出口：登入成功（complete）、
  /// 登出／離開連結／換到別的身分（[_abandonReauth]，等待中的請求收到 401 的錯誤）。
  Future<void> _reauthenticate() async {
    final existing = _reauth;
    if (existing != null) return existing.future;
    final waiting = Completer<void>();
    _reauth = waiting;
    _reauthAccount = session?.email;
    await _forgetSession();
    _lock(forLink: linkCode != null, message: '登入已失效，請重新登入。');
    notifyListeners();
    try {
      await waiting.future;
    } finally {
      if (identical(_reauth, waiting)) _reauth = null;
    }
    if (phase == Phase.updateRequired) return;
    phase = Phase.ready;
    notifyListeners();
  }

  void _abandonReauth({bool accountChanged = false}) {
    final waiting = _reauth;
    _reauth = null;
    _reauthAccount = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(accountChanged
          ? ArthurDriveException(401, 'account_changed', '已經換成另一個帳號登入，剛才的動作沒有送出')
          : ArthurDriveException(401, 'unauthorized', '登入已失效'));
    }
  }

  // ------------------------------------------------------------ 網址（App Links、分享的網址）

  /// 打開阿舍雲的網址：經由連結、某一個項目（#item=）、某一筆分享、或擁有者的位置。
  Future<void> openRoute(DriveRoute route) async {
    final wasLink = linkCode;
    if (route.isLink) {
      linkCode = route.link;
    } else if (route.space != null || route.item != null) {
      linkCode = null;
    }
    if (linkCode != wasLink || phase != Phase.ready) {
      if (linkCode != wasLink) _abandonReauth();
      pendingRoute = route;
      await boot();
      return;
    }
    _routes.add(route);
  }

  /// 網址打不開時的那一句話：不存在、不見了、在垃圾桶、沒有權限都一樣（服務也不透露是哪一種）。
  static const itemNotFound = '找不到這個項目，或你目前登入的帳號沒有權限。';

  /// 換成這個人要打開的位置：
  /// - #item=<代號>：問服務這個項目對自己要從哪裡打開（照自己的權限）；是檔案就打開它所在的資料夾。
  /// - 舊的分享網址（#space=s12）而自己不是那一筆的成員：擁有者換成雲端硬碟裡的位置，其他人換成自己看得到它的空間。
  /// 找不到或沒有權限回 null。
  Future<DriveRoute?> resolve(DriveRoute route) async {
    try {
      if (route.item != null) {
        final place = await client.itemPlace(route.item!);
        final path = place.isFile ? (place.path.contains('/') ? place.path.substring(0, place.path.lastIndexOf('/')) : '') : place.path;
        return DriveRoute(space: place.space, path: path);
      }
      final shareId = route.shareId;
      if (shareId == null) return null;
      final location = await client.shareLocation(shareId);
      return DriveRoute(space: location.space, path: [location.path, route.path].where((p) => p.isNotEmpty).join('/'));
    } on ArthurDriveException catch (e) {
      if (e.status == 404 || e.status == 403) return null;
      rethrow;
    }
  }

  /// 重新拿一次這個人能進的空間：App 開著之後才分享給他的，不在登入時拿的清單裡。
  Future<void> refreshSpaces() async {
    if (link != null || session == null) return;
    me = await client.me();
    notifyListeners();
  }

  /// 離開連結，回到自己的帳號。
  Future<void> leaveLink() async {
    _abandonReauth();
    linkCode = null;
    link = null;
    await boot();
  }

  // ------------------------------------------------------------ 傳輸

  /// Android：下載完成的檔案請系統掃描，圖片、影片才會出現在相簿。
  final mediaScan = MediaScan();

  /// 下載好了（或失敗）時顯示一句。
  final downloadNotices = DownloadNotices(showRootSnack);

  void _onTransfers(List<TransferJob> jobs) {
    unawaited(mediaScan.onTransfers(jobs));
    downloadNotices.onTransfers(jobs);
    transferring = jobs.any((j) => j.state == JobState.running);
    final active = jobs.any((j) => j.state == JobState.running || j.state == JobState.queued);
    Background.instance.setActive(active, count: jobs.where((j) => !j.state.finished).length);
    // 只看「現在這個身分」（這條連結＋現在的帳號）的工作：別的帳號、別的連結的工作在等登入，
    // 不該把正在看的公開連結鎖起來（那些工作在傳輸頁寫著要登入）。
    if (phase == Phase.ready && session == null && queue.waitingForLoginAs(link: linkCode, account: transferAccount)) {
      _lock(forLink: linkCode != null, message: '登入已失效，請重新登入後繼續傳輸。');
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _offlineTimer?.cancel();
    unawaited(queue.stop());
    client.close();
    _routes.close();
    super.dispose();
  }
}

/// 傳輸佇列的連結隨機碼存在系統的安全儲存區（Android Keystore、Windows DPAPI、Mac 鑰匙圈），
/// 不放進 transfers.json。
class _SecureSecrets implements SecretStore {
  const _SecureSecrets(this.storage);
  final FlutterSecureStorage storage;

  @override
  Future<String?> read(String key) => storage.read(key: key);

  @override
  Future<void> write(String key, String value) => storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => storage.delete(key: key);
}
