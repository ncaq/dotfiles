# ComfyUIの出力画像をseminarのchihiro共有へ直接保存するための設定。
#
# コンテナはファイルシステム隔離されているので、
# CIFSマウントをbind mountで見せた上で、
# ComfyUIの`--output-directory`で出力先を切り替える。
#
# `/mnt/chihiro`本体のマウントはuid=1000(ncaq),gid=100(users)の見せ方だが、
# `privateUsers = "pick"`のコンテナからはUIDがマップされず書き込めない。
# CIFSはidmapped mountに対応していないため(kernel 6.18時点でEINVAL)、
# idmapオプションのbind mountによる解決もできない。
# そこでコンテナ専用に同じ共有のcomfyui-outputサブディレクトリを別にマウントする。
#
# コンテナ内部でのマウント定義にはできない。
# カーネルはcifsに`FS_USERNS_MOUNT`フラグを付けていないため、
# ユーザ名前空間内からのcifsマウントはEPERMで拒否される(実機確認済み)。
# 代わりにホストのマウントユニットを、コンテナの起動と停止に連動させる。
{
  lib,
  config,
  utils,
  seminarCifs,
  ...
}:
let
  inherit (config.local.comfyui) outputDir;
  # コンテナ専用のCIFSマウントのホスト側パス。
  hostMountParent = "/run/comfyui-cifs";
  hostMountPoint = "${hostMountParent}/output";
  mountUnit = "${utils.escapeSystemdPath hostMountPoint}.mount";
  inherit (seminarCifs) baseMountOptions mkRetryService;
in
{
  options.local.comfyui.outputDir = lib.mkOption {
    type = lib.types.str;
    default = "/mnt/chihiro/comfyui-output";
    description = ''
      ComfyUIが画像や動画を書き出すディレクトリ。

      コンテナ内から見えるパスだが、
      ホストからも`/mnt/chihiro`のCIFSマウント越しに同じパスで見える。
      そのため`workflow/cli.nix`のコマンドは、
      この値をそのまま利用者へ見せるパスとして使える。

      ncaqがseminar上で見るパスとも揃えてある。
    '';
  };
  config = {
    containers.comfyui = {
      config = {
        services.comfyui.extraArgs = [
          "--output-directory"
          outputDir
        ];
        # nixpkgsのモジュールは`ProtectSystem=strict`で、
        # 書き込めるのがStateDirectoryのdataDirだけなので出力先を追加する。
        systemd.services.comfyui.serviceConfig.ReadWritePaths = [ outputDir ];
      };
      # 誰でも書けるモードのマウントなのでidmapは不要。
      extraFlags = [ "--bind=${hostMountPoint}:${outputDir}" ];
    };
    systemd = {
      mounts = [
        {
          # seminarへ届いて資格情報が展開されてからマウントする。
          # コンテナはソケットアクティベーションでブート後に起動するため、
          # 通常はどちらも満たされている。
          wants = [
            "seminar-online.service"
            "sops-install-secrets.service"
          ];
          after = [
            "seminar-online.service"
            "sops-install-secrets.service"
          ];
          # 失敗した時の扱いは`nixos/client/seminar-cifs.nix`の`mkRetryService`に書いている。
          unitConfig = {
            # wantedByは設定しない。
            # `container@comfyui`のRequiresMountsForが必要時にpullする。
            # コンテナが停止して誰も必要としなくなったら自動でアンマウントする。
            StopWhenUnneeded = true;
            OnFailure = [ "comfyui-cifs-retry.service" ];
            StartLimitIntervalSec = 600;
            StartLimitBurst = 5;
          };
          what = "//seminar/chihiro/comfyui-output";
          where = hostMountPoint;
          type = "cifs";
          # 資格情報は`nixos/client/cifs.nix`と同じものを使う。
          options = lib.concatStringsSep "," (
            baseMountOptions config.sops.templates."cifs-credentials".path
            ++ [
              # コンテナのUIDはpickで毎起動変わるため、
              # 誰でも書けるモードにしてUID非依存で書き込めるようにする。
              # このマウントは0700の親ディレクトリで隠されているので、
              # ホストの一般ユーザからはアクセスできない。
              # サーバ側の認証と所有権はマウント資格情報(ncaq)で決まるので、
              # どのUIDで書いてもseminar上ではncaqのファイルになる。
              "dir_mode=0777"
              "file_mode=0666"
              # `nofail`は意図的に付けない。
              # wantedByを持たずブート時に引き込まれないため、
              # remote-fs.target経由でブートをブロックする経路がそもそもなく、
              # 失敗はコンテナの起動失敗として顕在化させて気付けるようにしたい。
            ]
          );
          mountConfig = {
            TimeoutSec = 30;
          };
        }
      ];
      services = {
        # extraFlagsのbind mountはbindMountsと違いRequiresMountsForが自動付与されないため、
        # 明示的に指定してコンテナ起動時にCIFSマウントを引き込む。
        # マウント失敗時はコンテナも起動しない。
        "container@comfyui".unitConfig.RequiresMountsFor = [ hostMountPoint ];
        # 再マウント直後に誰も必要としていなければStopWhenUnneededですぐ外れるが、
        # 到達性の回復を待つ経路を作ることで、
        # seminarの一時的なダウン後に自動復旧できるようにする。
        comfyui-cifs-retry = mkRetryService {
          name = "comfyui-cifs";
          description = "Retry mounting ComfyUI CIFS output after failure";
          inherit mountUnit;
        };
      };
      tmpfiles.rules = [
        "d ${hostMountParent} 0700 root root - -"
        "d ${hostMountPoint} 0700 root root - -"
      ];
    };
  };
}
