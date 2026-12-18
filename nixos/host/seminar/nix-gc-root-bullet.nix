# masterのbulletの構成のクロージャを、seminarのストアにGC rootとして残します。
#
# bulletのクロージャはモデルのファイルを含んで300GiB近くあり、
# そのうち約190GiBはseminarの構成に含まれません。
# GCは毎朝それを消すので、
# その日の最初のCIはbulletのクロージャをniks3から取得し直して10分から20分ほど余計にかかり、
# 削除と取得と書き込みを毎日繰り返していました。
# https://github.com/ncaq/dotfiles/issues/1952
#
# rootにするのはデプロイ済みの構成ではなく、CIが見るmasterの構成です。
# masterのリビジョンが前回と同じ日は評価もビルドもせずに終わり、
# 変わった日も取得するのは既にストアにあるものを除いた差分だけです。
# flakeのinputはCIがniks3へ登録しているので、GitHubから取得するのはこのflake自身の先頭だけです。
#
# GCの前に動かしますが、GCのタイマーとは繋げません。
# 更新が見送られたり失敗したりしても古いrootは残るので、GCはそのまま動いてよく、
# 繋げるとその日のGCまで止まるためです。
# 更新の途中でGCと重なっても、
# 取得中のパスはNixの一時的なrootで守られるので消されません。
{
  config,
  lib,
  pkgs,
  hardening,
  ...
}:
let
  serviceName = "nix-gc-root-bullet";
  # `github:`の型で取るとGitHubのアーカイブが元になり、
  # Git LFSのファイルが実体ではなくポインタのまま入るので、
  # CIがビルドしたものとは別の構成になってキャッシュに当たりません。
  # gitの型で取って、`lfs=1`で実体にします。
  # flake.nixの`self.lfs`は、外からURLで参照された時には効きません。
  # 履歴は要らないので`shallow=1`で先頭だけを取ります。
  repository = "git+https://github.com/ncaq/dotfiles";
  fetchOptions = "shallow=1&lfs=1";
  attribute = "nixosConfigurations.bullet.config.system.build.toplevel";
  update = pkgs.writeShellApplication {
    name = serviceName;
    # Nixはgitの型のflakeを取得する時に`git`のコマンドを呼びます。
    runtimeInputs = [
      config.nix.package
      pkgs.git
      pkgs.jq
    ];
    text = ''
      state="$STATE_DIRECTORY"
      # ブランチの先頭は取得のキャッシュに残るので、`--refresh`で必ず問い合わせ直します。
      rev=$(nix flake metadata --refresh --json '${repository}?ref=master&${fetchOptions}' | jq -r .locked.rev)
      if [[ -f "$state/rev" && "$(< "$state/rev")" == "$rev" ]]; then
        echo "masterは前回と同じ$revなので、rootの更新は行いません"
        exit 0
      fi
      echo "master($rev)のbulletの構成をrootにします"
      # `--max-jobs 0`でローカルでのビルドを禁じて、キャッシュにあるものだけを取得します。
      # masterが進んだ直後でCIがまだキャッシュへ登録していない時は、
      # seminarでbulletの構成をビルドし始めずに失敗して、古いrootのまま次の回に回します。
      # NixOSの構成のtoplevelや`etc`のような軽いderivationは`allowSubstitutes = false`で、
      # キャッシュにあってもローカルでビルドしようとするので、
      # `always-allow-substitutes`でキャッシュから取らせます。
      nix build \
        --max-jobs 0 \
        --option always-allow-substitutes true \
        --out-link "$state/nixos-bullet" \
        "${repository}?rev=$rev&${fetchOptions}#${attribute}"
      printf '%s\n' "$rev" > "$state/rev"
    '';
  };
in
{
  systemd.services.${serviceName} = {
    description = "Keep the closure of bullet on master as a Nix GC root";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = {
      # `ProtectSystem = "strict"`の下ではstoreへ直接書けないので、
      # rootでもnix-daemon経由で操作します。
      NIX_REMOTE = "daemon";
      # `ProtectHome`でrootのホームへ書けないので、
      # 取得と評価のキャッシュの書き先をCacheDirectoryへ向けます。
      # `%C`はsystemdの指定子で、キャッシュのルートの`/var/cache`に展開されます。
      XDG_CACHE_HOME = "%C/${serviceName}";
    };
    # GCと同じように、負荷が高い時は始めずに時間を置いて確かめ直します。
    serviceConfig =
      hardening.network
      // config.local.nixStoreMaintenance.retryServiceConfig
      // {
        Type = "oneshot";
        ExecStart = lib.getExe update;
        StateDirectory = serviceName;
        CacheDirectory = serviceName;
        # 普段は差分の取得だけで数分で終わります。
        # 初回やモデルの入れ替えの後は大きなファイルを取得するので余裕を持たせますが、
        # 毎日動くので、次の回に重なるほど長くは待ちません。
        # 途中で止められても古いrootは残ります。
        TimeoutStartSec = "4h";
        # 急ぐものではないので、同居するCIや公開サービスへリソースを譲ります。
        Nice = 19;
        CPUSchedulingPolicy = "idle";
        IOSchedulingClass = "idle";
      };
  };

  systemd.timers.${serviceName} = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # GC(`pkgs/nix-store-maintenance/module.nix`の08:00)の1時間前に動かします。
      # 負荷で見送りが続くとGCより後になりますが、その日は古いrootがGCから守られるだけです。
      OnCalendar = "*-*-* 07:00:00 Asia/Tokyo";
      # seminarが止まっていて時刻を逃した回は、次の起動の時に動かします。
      Persistent = true;
    };
  };
}
