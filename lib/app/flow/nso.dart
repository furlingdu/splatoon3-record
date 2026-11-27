part of 'package:splatoon3record/app/controller.dart';

extension AppNSOFlow on AppController {
  Future<void> LoadLegacy() async {
    Legacy = await LegacySecret.Load(Directories);
    if (Legacy == null) return;
    if (Vault.Data['legacyMigrated'] == true) return;
    final Import = LegacySecret.NeedsMigration(Vault.Data, Legacy);
    if (Import) {
      for (final Account in LegacySecret.Accounts(Legacy!)) {
        if (Accounts.any((Item) => Item.Id == Account.Id)) continue;
        Accounts.add(Account);
      }
      if (CurrentNSOId == null) CurrentNSOId = LegacySecret.Current(Legacy!);
      NormalizeCurrentAccount();
    }
    final Data = Map<String, dynamic>.from(Vault.Data);
    Data['legacyMigrated'] = true;
    if (Import) {
      Data['nsoAccounts'] = Accounts.map((Item) => Item.ToMap()).toList();
      if (CurrentNSOId != null) Data['currentNSOAccountId'] = CurrentNSOId;
    }
    try {
      await Vault.Save(Data);
    } catch (Cause) {
      await Logs.App('legacy migrate save failed $Cause');
    }
  }

  /// Drops imported accounts whose session Nintendo rejected, leaving the other
  /// accounts untouched.
  Future<void> PruneLegacyAccounts() async {
    final Removed = Accounts.where(LegacySecret.IsStaleImport).toList();
    if (Removed.isEmpty || Removed.length == Accounts.length) return;
    Accounts.removeWhere(LegacySecret.IsStaleImport);
    NormalizeCurrentAccount();
    final Data = Map<String, dynamic>.from(Vault.Data);
    Data['nsoAccounts'] = Accounts.map((Item) => Item.ToMap()).toList();
    Data['currentNSOAccountId'] = CurrentNSOId;
    if (Data['nsoSessions'] is Map) {
      final Sessions = Map<String, dynamic>.from(Data['nsoSessions'] as Map);
      for (final Account in Removed) {
        Sessions.remove(Account.Id);
      }
      Data['nsoSessions'] = Sessions;
    }
    try {
      await Vault.Save(Data);
      await Logs.App('nso prune stale id=${Removed.map((Item) => Item.Id).join(',')} left=${Accounts.length}');
    } catch (Cause) {
      await Logs.App('nso prune save failed $Cause');
    }
  }

  /// Keeps [CurrentNSOId] pointing at a bound account after a deletion or a
  /// legacy import.
  void NormalizeCurrentAccount() {
    if (CurrentNSOId != null && Accounts.any((Item) => Item.Id == CurrentNSOId)) return;
    CurrentNSOId = Accounts.isEmpty ? null : Accounts.first.Id;
  }

  String? NSOName() {
    for (final Account in Accounts) {
      if (Account.Id == CurrentNSOId) return Account.Nickname;
    }
    return null;
  }

  Future<NSOBackendStatus?> CheckNSOBackend() {
    final Running = _BackendCheck;
    if (Running != null) return Running;
    return _BackendCheck = _RunNSOBackendCheck().whenComplete(() => _BackendCheck = null);
  }

  Future<NSOBackendStatus> _RunNSOBackendCheck() async {
    NSOBackendBusy = true;
    Notify();
    try {
      NSOBackend = await const NSOBackendProbe().ProbeAll(NSO.Servers);
    } catch (Cause) {
      NSOBackend = NSOBackendStatus(Url: NSO.Servers.first, State: NSOBackendState.Offline, Error: NSOService.ErrorText(Cause));
    } finally {
      NSOBackendBusy = false;
      Notify();
    }
    return NSOBackend!;
  }

  void CancelNSOBackendBlock() {
    NSOBackendBlocked = false;
    Notify();
  }

  Future<void> StartNSOLogin([String? AccountId, bool Force = false]) async {
    if (AuthBusy) return;
    if (!Force) {
      final Backend = await CheckNSOBackend();
      if (Backend == null || !Backend.Online) {
        NSOBackendBlocked = true;
        Notify();
        return;
      }
    }
    NSOBackendBlocked = false;
    if (AccountId == null) {
      await BeginNSOAuth();
      return;
    }
    final Matches = Accounts.where((Item) => Item.Id == AccountId);
    if (Matches.isEmpty) return;
    final Account = Matches.first;
    if (Account.NeedsAuth) {
      await BeginNSOAuth();
      return;
    }
    await NSORefresh(Account);
    if (Account.NeedsAuth) {
      await BeginNSOAuth();
      return;
    }
    StartNSOPoll();
  }

  Future<void> BeginNSOAuth() async {
    if (AuthBusy) return;
    AuthBusy = true;
    Notify();
    try {
      LastAuthState = null;
      PendingAuth = NSO.BeginAuth();
      final Data = Map<String, dynamic>.from(Vault.Data);
      Data['nsoAuth'] = <String, dynamic>{'url': PendingAuth!.Url, 'state': PendingAuth!.State, 'verifier': PendingAuth!.Verifier, 'at': DateTime.now().millisecondsSinceEpoch};
      await Vault.Save(Data);
      if (PlatformInfo.Mobile) {
        Notice = '登录链接已生成，请在浏览器中完成 Nintendo 登录';
        return;
      }
      final Ok = await launchUrl(Uri.parse(PendingAuth!.Url), mode: LaunchMode.externalApplication);
      Notice = Ok ? '请在浏览器中完成 Nintendo 登录' : '无法打开 Nintendo 登录页面';
    } catch (Cause) {
      Notice = '$Cause';
    } finally {
      AuthBusy = false;
      Notify();
    }
  }

  Future<void> OpenAuth() async {
    final Auth = PendingAuth;
    if (Auth == null) {
      Notice = '请先获取 Nintendo 登录链接';
      Notify();
      return;
    }
    try {
      final Ok = await launchUrl(Uri.parse(Auth.Url), mode: LaunchMode.externalApplication);
      Notice = Ok ? '请在浏览器中完成 Nintendo 登录' : '无法打开 Nintendo 登录页面';
    } catch (Cause) {
      Notice = '$Cause';
    }
    Notify();
  }

  Future<void> SubmitAuth(String Value) async {
    final Text = Value.trim();
    if (Text.isEmpty) {
      Notice = '请粘贴 Nintendo 登录回调链接';
      Notify();
      return;
    }
    final Callback = NSOAuthCallback.ParseInput(Text);
    if (Callback == null) {
      Notice = '未识别 Nintendo 登录回调链接';
      Notify();
      return;
    }
    await Logs.Login('nso callback input length=${Text.length} code=${Callback.Code.isNotEmpty} error=${Callback.Error.isNotEmpty}');
    await CompleteNSOAuth(Callback);
  }

  Future<void> HandleNSOLink(Uri Link) async {
    final Callback = NSOAuthCallback.Parse(Link);
    if (Callback == null) return;
    await Logs.Login('nso callback fragment=${Link.fragment.isNotEmpty} query=${Link.query.isNotEmpty} code=${Callback.Code.isNotEmpty} error=${Callback.Error.isNotEmpty}');
    await CompleteNSOAuth(Callback);
  }

  Future<void> CompleteNSOAuth(NSOAuthCallback Callback) async {
    if (AuthBusy) return;
    if (Callback.State.isNotEmpty && Callback.State == LastAuthState) return;
    final Auth = PendingAuth;
    if (Auth == null) {
      Notice = 'Nintendo 登录会话已过期，请重新登录';
      Notify();
      return;
    }
    if (Callback.Error.isNotEmpty) {
      Notice = 'Nintendo 登录失败：${Callback.Error}';
      Notify();
      return;
    }
    if (Callback.State != Auth.State || Callback.Code.isEmpty) {
      Notice = 'Nintendo 登录回调无效';
      Notify();
      return;
    }
    AuthBusy = true;
    Notice = '正在完成 Nintendo 登录…';
    Notify();
    try {
      final Token = await NSO.Exchange(Callback.Code, Auth.Verifier);
      final Session = await NSO.Login(Token);
      final Existing = Accounts.where((Item) => Item.Id == Session.NaId).toList();
      if (Existing.isEmpty && Accounts.length >= Config.MaxNSOAccounts) throw StateError('最多绑定 5 个 NSO 账户');
      final Account = Existing.isEmpty
          ? NSOAccount(Id: Session.NaId, Nickname: Session.Nickname, Session: Token, Token: NSOToken(BulletToken: Session.BulletToken, GToken: Session.GToken, Language: Session.Language, Country: Session.Country, UserAgent: Config.UserAgent, ExpiresAt: Session.ExpiresAt), AddedAt: DateTime.now().millisecondsSinceEpoch)
          : Existing.first;
      Account.Session = Token;
      Account.Nickname = Session.Nickname;
      Account.Token = NSOToken(BulletToken: Session.BulletToken, GToken: Session.GToken, Language: Session.Language, Country: Session.Country, UserAgent: Config.UserAgent, ExpiresAt: Session.ExpiresAt);
      Account.State = 'connected';
      Account.Error = null;
      Account.NeedsAuth = false;
      Account.LastRefreshAt = DateTime.now().millisecondsSinceEpoch;
      if (Existing.isEmpty) Accounts.add(Account);
      NSOSessions[Account.Id] = Session;
      CurrentNSOId = Account.Id;
      LastAuthState = Auth.State;
      PendingAuth = null;
      NSOErrorText = null;
      final Data = Map<String, dynamic>.from(Vault.Data);
      Data.remove('nsoAuth');
      Data['currentNSOAccountId'] = CurrentNSOId;
      final Sessions = Data['nsoSessions'] is Map ? Map<String, dynamic>.from(Data['nsoSessions'] as Map) : <String, dynamic>{};
      Sessions[Account.Id] = <String, dynamic>{
        'gToken': Session.GToken,
        'bulletToken': Session.BulletToken,
        'naId': Session.NaId,
        'coralUserId': Session.CoralUserId,
        'language': Session.Language,
        'country': Session.Country,
        'version': Session.Version,
        'expiresAt': Session.ExpiresAt,
        'nickname': Session.Nickname,
      };
      Data['nsoSessions'] = Sessions;
      if (NSO.CachedAuth != null) Data['nsoAuthToken'] = <String, dynamic>{'token': NSO.CachedAuth, 'expiresAt': NSO.CachedAuthExpires};
      await Vault.Save(Data);
      await SaveVaultAccounts();
      Notice = 'Nintendo 登录成功';
      StartNSOPoll();
      PushStatus();
    } catch (Cause) {
      final Reason = NSOService.ErrorText(Cause);
      await Logs.Login('nso authorize failed $Cause');
      NSOErrorText = Reason;
      Notice = 'Nintendo 登录失败：$Reason';
    } finally {
      AuthBusy = false;
      Notify();
    }
  }

  Future<void> LoadVaultAccounts() async {
    if (Vault.Data['nsoAuth'] is Map) {
      final Auth = Map<String, dynamic>.from(Vault.Data['nsoAuth'] as Map);
      final At = (Auth['at'] as num?)?.toInt() ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - At < 900000) {
        PendingAuth = NSOAuthRequest(Url: '${Auth['url'] ?? ''}', State: '${Auth['state'] ?? ''}', Verifier: '${Auth['verifier'] ?? ''}');
      }
    }
    if (Vault.Data['currentNSOAccountId'] is String) {
      CurrentNSOId = Vault.Data['currentNSOAccountId'] as String;
    }
    if (Vault.Data['nsoAccounts'] is! List) return;
    final Items = Vault.Data['nsoAccounts'] as List;
    for (final Item in Items) {
      if (Item is! Map) continue;
      final Account = NSOAccount.FromMap(Map<String, dynamic>.from(Item));
      if (Account.Id.isEmpty || Account.Session.isEmpty) continue;
      final Index = Accounts.indexWhere((Value) => Value.Id == Account.Id);
      if (Index >= 0) Accounts[Index] = Account; else Accounts.add(Account);
    }
    NormalizeCurrentAccount();
  }

  Future<void> SaveVaultAccounts() async {
    final Data = Map<String, dynamic>.from(Vault.Data);
    Data['nsoAccounts'] = Accounts.map((Item) => Item.ToMap()).toList();
    await Vault.Save(Data);
  }

  Future<void> NSOConnect() async {
    if (Accounts.isEmpty) return;
    for (final Account in Accounts) {
      if (Account.NeedsAuth) continue;
      final Cached = Vault.Data['nsoSessions'] is Map && (Vault.Data['nsoSessions'] as Map)[Account.Id] is Map
          ? Map<String, dynamic>.from((Vault.Data['nsoSessions'] as Map)[Account.Id] as Map)
          : null;
      if (Cached != null && (Cached['expiresAt'] as num?)?.toInt() != null && (Cached['expiresAt'] as num).toInt() > DateTime.now().millisecondsSinceEpoch + 300000 && '${Cached['bulletToken'] ?? ''}'.isNotEmpty) {
        final Session = NSOSession(
          Session: Account.Session,
          GToken: '${Cached['gToken'] ?? ''}',
          BulletToken: '${Cached['bulletToken'] ?? ''}',
          NaId: '${Cached['naId'] ?? ''}',
          CoralUserId: '${Cached['coralUserId'] ?? ''}',
          Language: '${Cached['language'] ?? 'en-GB'}',
          Country: '${Cached['country'] ?? 'JP'}',
          Version: '${Cached['version'] ?? NSOService.AppVersion}',
          ExpiresAt: (Cached['expiresAt'] as num).toInt(),
          Nickname: '${Cached['nickname'] ?? Account.Nickname}',
        );
        NSOSessions[Account.Id] = Session;
        Account.State = 'connected';
        Account.Error = null;
        if (CurrentNSOId == null) CurrentNSOId = Account.Id;
        continue;
      }
      if (Account.Session.isEmpty) continue;
      await NSORefresh(Account);
    }
    StartNSOPoll();
    PushStatus();
  }

  Future<void> NSORefresh(NSOAccount Account) async {
    if (Account.State == 'connecting') return;
    Account.State = 'connecting';
    NSOErrorText = null;
    Notify();
    try {
      final Session = await NSO.Login(Account.Session);
      NSOSessions[Account.Id] = Session;
      Account.Token = NSOToken(BulletToken: Session.BulletToken, GToken: Session.GToken, Language: Session.Language, Country: Session.Country, UserAgent: Config.UserAgent, ExpiresAt: Session.ExpiresAt);
      Account.State = 'connected';
      Account.Error = null;
      Account.NeedsAuth = false;
      NSOErrorText = null;
      Account.LastRefreshAt = DateTime.now().millisecondsSinceEpoch;
      if (CurrentNSOId == null) CurrentNSOId = Account.Id;
      final Data = Map<String, dynamic>.from(Vault.Data);
      final Sessions = Data['nsoSessions'] is Map ? Map<String, dynamic>.from(Data['nsoSessions'] as Map) : <String, dynamic>{};
      Sessions[Account.Id] = <String, dynamic>{
        'gToken': Session.GToken,
        'bulletToken': Session.BulletToken,
        'naId': Session.NaId,
        'coralUserId': Session.CoralUserId,
        'language': Session.Language,
        'country': Session.Country,
        'version': Session.Version,
        'expiresAt': Session.ExpiresAt,
        'nickname': Session.Nickname,
      };
      Data['nsoSessions'] = Sessions;
      if (NSO.CachedAuth != null) Data['nsoAuthToken'] = <String, dynamic>{'token': NSO.CachedAuth, 'expiresAt': NSO.CachedAuthExpires};
      await Vault.Save(Data);
      if (Session.Nickname.isNotEmpty) Account.Nickname = Session.Nickname;
      await SaveVaultAccounts();
    } catch (Cause) {
      final Reason = NSOService.ErrorText(Cause);
      final NeedsAuth = NSOService.AuthInvalid(Cause);
      final Changed = Account.NeedsAuth != NeedsAuth;
      await Logs.Login('nso refresh failed account=${Account.Id} needsAuth=$NeedsAuth $Cause');
      Account.State = NeedsAuth ? 'expired' : 'error';
      Account.Error = Reason;
      Account.NeedsAuth = NeedsAuth;
      NSOErrorText = Reason;
      NSOSessions.remove(Account.Id);
      if (Changed) await SaveVaultAccounts();
    }
    PushStatus();
  }

  void StartNSOPoll() {
    NSOClock?.cancel();
    if (NSOSessions.isEmpty) {
      if (Accounts.any((Item) => Item.State != 'connected' && Item.Session.isNotEmpty && !Item.NeedsAuth)) {
        NSOClock = Timer(const Duration(minutes: Config.NSORetryMinutes), () {
          unawaited(NSOConnect());
        });
      }
      return;
    }
    NSOClock = Timer.periodic(const Duration(seconds: Config.NSOPollSeconds), (_) => PollNSO());
    unawaited(PollNSO());
  }

  Future<void> PollNSO() async {
    if (NSOBusy || NSOSessions.isEmpty) return;
    NSOBusy = true;
    try {
      for (final Account in Accounts) {
        final Session = NSOSessions[Account.Id];
        if (Session == null || Account.State != 'connected') continue;
        try {
          final Latest = await NSO.Latest(Session);
          final Data = Latest['data'] is Map ? Latest['data'] as Map : const <String, dynamic>{};
          final History = Data['latestBattleHistories'] is Map ? Data['latestBattleHistories'] as Map : const <String, dynamic>{};
          final Groups = History['historyGroups'] is Map ? History['historyGroups'] as Map : const <String, dynamic>{};
          final Nodes = Groups['nodes'] is List ? Groups['nodes'] as List : const <dynamic>[];
          var Added = 0;
          for (final Group in Nodes) {
            if (Group is! Map) continue;
            final Details = Group['historyDetails'] is Map ? Group['historyDetails'] as Map : const <String, dynamic>{};
            final Items = Details['nodes'] is List ? Details['nodes'] as List : const <dynamic>[];
            for (final Item in Items) {
              if (Item is! Map || Added >= 8) continue;
              final Id = '${Item['id'] ?? ''}';
              if (Id.isEmpty || Archive.Matches.any((Match) => Match.MatchId == Id)) continue;
              final Detail = await NSO.Detail(Session, Id);
              final Match = NSOBattle.FromDetail(Detail, Account.Id, Account.Nickname);
              if (Match == null || !Match.TimeExact || Match.Duration <= 0) continue;
              if (!MatchFilter.ShouldRecord(Match, SettingsValue)) Match.SkipReason = MatchFilter.SkipReason(Match);
              Archive.Matches.insert(0, Match);
              await Archive.Save(Match);
              Account.LastMatchAt = Match.EndAt;
              Added++;
              if (Match.SkipReason == null) ScheduleArchive(Match);
            }
          }
          if (Added > 0) PushStatus();
          try {
            await PollCoop(Account, Session);
          } catch (Cause) {
            await Logs.App('coop poll failed ${Account.Id} $Cause');
          }
        } catch (Cause) {
          if ('$Cause'.contains('9403') || '$Cause'.contains('9404') || '$Cause'.contains('登录已过期') || '$Cause'.contains('HTTP 401')) {
            await NSORefresh(Account);
          }
        }
      }
    } finally {
      NSOBusy = false;
    }
  }

  Future<void> PollCoop(NSOAccount Account, NSOSession Session) async {
    final Latest = await NSO.CoopLatest(Session);
    final Data = Latest['data'] is Map ? Latest['data'] as Map : const <String, dynamic>{};
    final Coop = Data['coopResult'] is Map ? Data['coopResult'] as Map : const <String, dynamic>{};
    final Groups = Coop['historyGroups'] is Map ? Coop['historyGroups'] as Map : const <String, dynamic>{};
    final Nodes = Groups['nodes'] is List ? Groups['nodes'] as List : const <dynamic>[];
    var Added = 0;
    for (final Group in Nodes) {
      if (Group is! Map) continue;
      final Details = Group['historyDetails'] is Map ? Group['historyDetails'] as Map : const <String, dynamic>{};
      final Items = Details['nodes'] is List ? Details['nodes'] as List : const <dynamic>[];
      for (final Item in Items) {
        if (Item is! Map || Added >= 8) continue;
        final Id = '${Item['id'] ?? ''}';
        if (Id.isEmpty || Archive.Matches.any((Match) => Match.MatchId == Id)) continue;
        final Detail = await NSO.CoopDetail(Session, Id);
        final Match = NSOBattle.FromCoopDetail(Detail, Account.Id, Account.Nickname);
        if (Match == null) continue;
        if (SettingsValue.RecordWork) {
          final Resolution = ResolveWork(Match.EndAt);
          Match.StartAt = Resolution.StartAt;
          Match.EndAt = Resolution.EndAt;
          Match.Duration = Resolution.Duration;
          Match.TimeExact = Resolution.Exact;
          Match.SkipReason = Match.Duration > 0 ? null : '未识别到打工开始画面';
          await Logs.App('coop match ${Match.MatchId} start=${Resolution.StartAt} end=${Resolution.EndAt} exact=${Resolution.Exact} source=${Resolution.Source}');
        } else {
          Match.SkipReason = '未开启打工模式录制';
        }
        Archive.Matches.insert(0, Match);
        await Archive.Save(Match);
        Account.LastMatchAt = Match.EndAt;
        Added++;
        if (Match.SkipReason == null) ScheduleArchive(Match);
      }
    }
    if (Added > 0) PushStatus();
  }

  Future<void> SelectNSOAccount(String Id) async {
    if (!Accounts.any((Item) => Item.Id == Id)) return;
    CurrentNSOId = Id;
    final Data = Map<String, dynamic>.from(Vault.Data);
    Data['currentNSOAccountId'] = Id;
    try {
      await Vault.Save(Data);
    } catch (Cause) {
      await Logs.App('nso select save failed id=$Id $Cause');
    }
    PushStatus();
  }

  Future<void> DeleteNSOAccount(String Id) async {
    final Index = Accounts.indexWhere((Item) => Item.Id == Id);
    if (Index < 0) {
      Notice = '该账户已不存在';
      PushStatus();
      await Logs.App('nso delete missing id=$Id');
      return;
    }
    if (Accounts.length <= 1) {
      Notice = '至少需要保留一个 NSO 账户';
      PushStatus();
      await Logs.App('nso delete rejected keep-one id=$Id');
      return;
    }
    Accounts.removeAt(Index);
    NormalizeCurrentAccount();
    NSOSessions.remove(Id);
    final Data = Map<String, dynamic>.from(Vault.Data);
    Data['nsoAccounts'] = Accounts.map((Item) => Item.ToMap()).toList();
    Data['currentNSOAccountId'] = CurrentNSOId;
    if (Data['nsoSessions'] is Map) {
      final Sessions = Map<String, dynamic>.from(Data['nsoSessions'] as Map);
      Sessions.remove(Id);
      Data['nsoSessions'] = Sessions;
    }
    try {
      await Vault.Save(Data);
      await Logs.App('nso delete ok id=$Id left=${Accounts.length}');
    } catch (Cause) {
      Notice = '账户已移除，但保存登录信息失败：$Cause';
      await Logs.App('nso delete save failed id=$Id $Cause');
    }
    PushStatus();
  }

}










