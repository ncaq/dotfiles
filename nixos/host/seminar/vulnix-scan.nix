# 稼働中のシステムの実行時クロージャを、vulnixで週に一度スキャンします。
#
# 結果はjournalに残るので、`journalctl -u vulnix-scan.service`で読みます。
# 報告されたものをどう扱うかは`docs/vulnerability-policy.md`に書いています。
#
# seminarだけで動かすのは、常時起動しているホストが他に無いからです。
# ホワイトリストは全てのホストのクロージャをまとめて扱っているので、
# 他のホストは手元で同じコマンドを実行して確かめます。
# https://github.com/ncaq/dotfiles/issues/1623
{
  config,
  pkgs,
  hardening,
  ...
}:
let
  serviceName = "vulnix-scan";
  # nixpkgsのvulnix 1.12.5は`__structuredAttrs`を使うderivationの`patches`を読めず、
  # nixpkgsがパッチで直したCVEまで報告します。
  # 上流のmasterにある修正
  # https://github.com/nix-community/vulnix/commit/3596c6974446200e7f30af0c0f60b021044d0192
  # はまだリリースに入っていないので、その差分だけを当てます。
  # 修正が入った版にnixpkgsが上がるとパッチが当たらずビルドが失敗するので、その時に消します。
  # システム全体のvulnixを差し替える必要は無いので、overlayにはせずここだけで使います。
  vulnix = pkgs.vulnix.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./vulnix-structuredattrs-patches.patch ];
  });
in
{
  systemd.services.${serviceName} = {
    description = "Scan the runtime closure of the current system for known vulnerabilities";
    # NVDのデータを取得します。
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = {
      # 動的なユーザはストアのデータベースを直接読めないので、
      # derivationの問い合わせをnix-daemonに任せます。
      NIX_REMOTE = "daemon";
      # 動的なユーザのホームは書き込めないので、Nixのキャッシュの書き先をCacheDirectoryにします。
      # `%C`はsystemdの指定子で、キャッシュのルートの`/var/cache`に展開されます。
      HOME = "%C/${serviceName}";
      XDG_CACHE_HOME = "%C/${serviceName}";
    };
    serviceConfig = hardening.network // {
      Type = "oneshot";
      # `-C`で実行時クロージャだけを見ます。
      # 既定の`--requisites`はビルド時依存まで含むので、ブートストラップ用のコンパイラなどまで報告されます。
      # NVDのデータは取得に時間がかかるので、CacheDirectoryに残して差分だけを取らせます。
      ExecStart = toString [
        "${vulnix}/bin/vulnix"
        "-C"
        "/run/current-system"
        "-w"
        "${../../../vulnix-whitelist.toml}"
        "--cache-dir"
        "%C/${serviceName}/nvd"
      ];
      # vulnixは報告する脆弱性があると2で終わります。
      # 対処しないと決めた本物の脆弱性は結果に残し続ける方針なので、
      # 失敗として扱うと毎週ユニットが失敗して、取得や実行の本当の失敗と区別できなくなります。
      SuccessExitStatus = [ 2 ];
      # ストアとNVDのキャッシュを読むだけなので、rootでは動かしません。
      DynamicUser = true;
      CacheDirectory = serviceName;
      ProtectProc = "invisible";
      ProcSubset = "pid";
      PrivateUsers = true;
      PrivateIPC = true;
      UMask = "0077";
      # 待ち受けはしません。
      SocketBindDeny = "any";
      # 初回はNVDの全ての年のデータを取得して取り込むので余裕を持たせます。
      TimeoutStartSec = "2h";
      # 急ぐものではないので、同居するCIや公開サービスへリソースを譲ります。
      Nice = 19;
      CPUSchedulingPolicy = "idle";
      IOSchedulingClass = "idle";
    };
  };

  systemd.timers.${serviceName} = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # 毎朝のGCのルートの更新(07:00)とGC(08:00)に重ならない時刻にします。
      OnCalendar = "Mon *-*-* 05:00:00 Asia/Tokyo";
      # seminarが止まっていて時刻を逃した回は、次の起動の時に動かします。
      Persistent = true;
    };
  };

  assertions = [
    {
      assertion = config.nix.enable;
      message = "${serviceName}: derivationの問い合わせにnix-daemonが要ります";
    }
  ];
}
