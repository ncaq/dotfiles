{
  lib,
  pkgs,
  config,
  inputs,
  localLib,
  ...
}:
{
  imports = [ inputs.niks3.nixosModules.niks3-auto-upload ];

  config = lib.mkMerge [
    {
      environment.systemPackages = [
        inputs.niks3.packages.${pkgs.stdenv.hostPlatform.system}.niks3
      ];
    }
    # niks3-privateは書き込みにも読み取りにもAPIトークンが要るので、
    # トークンを復号できるホストでだけ使う。
    # 暗号鍵が無いホストでシークレットを宣言すると、復号に失敗するため(`nixos/core/sops.nix`)。
    # キャッシュサーバとしても足さないのは、
    # netrcが無いと問い合わせが認証で失敗するだけになるため。
    (lib.mkIf config.local.keyHolder.capabilities.encrypt {
      services.niks3-auto-upload = {
        enable = true;
        # 公開する側の`nixos/host/seminar/niks3.nix`と同じ定義からURLを組み立てる。
        serverUrl = localLib.niks3TailscaleUrl {
          name = "niks3-private";
          inherit (config.local.tailscale) tailnet;
        };
        authTokenFile = config.sops.secrets."niks3-private-client-api-token".path;
      };

      nix.settings = {
        # URLと鍵は`lib/nix-caches.nix`に書いている。
        # tailnet経由のniks3-privateの方が高速なため、
        # `services.niks3.priority`でniks3-publicより高優先にしている。
        substituters = map (cache: cache.url) localLib.nixCaches.private;
        trusted-public-keys = map (cache: cache.key) localLib.nixCaches.private;
        # niks3-privateはprivateリポジトリのCIへreadを許すために、
        # readにも認証を要求している(`nixos/host/seminar/niks3.nix`)。
        # substituterとして読むのはnix-daemonなので、
        # Nixのnetrcで書き込みと同じAPIトークンをBasic認証のパスワードとして送る。
        # niks3はユーザ名を無視する。
        # NixはHTTPの転送のたびにnetrcを読み直すので、
        # トークンを変えてもnix-daemonの再起動は要らない。
        # `netrc-file`はホストに1つだけなので、
        # 他のサイトの認証情報が要る時はこのテンプレートに行を足す。
        # 上の`substituters`は`localLib.nixCaches.private`の全てを足すが、
        # 認証情報はキャッシュごとに違うので、netrcの行はここに個別に書く。
        # `private`にキャッシュを足した時は、ここにも行を足す。
        netrc-file = config.sops.templates."nix-netrc".path;
      };

      sops = {
        secrets."niks3-private-client-api-token" = {
          sopsFile = ../../secrets/niks3-private.yaml;
          key = "api_token";
        };
        templates."nix-netrc" = {
          content = ''
            machine ${
              localLib.niks3TailscaleHost {
                name = "niks3-private";
                inherit (config.local.tailscale) tailnet;
              }
            } login nix password ${config.sops.placeholder."niks3-private-client-api-token"}
          '';
          owner = "root";
          # 信頼できるとしたユーザが、
          # `nix path-info --store`のようにnix-daemonを介さずキャッシュを読む時にも認証を載せられるようにする。
          # wheelのユーザはsudoで元の秘密情報を読めるので、
          # 読めるようにしても権限は広がらない。
          # netrcを読めないユーザのNixが、
          # nix-daemonを介さずにこのキャッシュを読むと、401を受けてエラーになる。
          # nix-daemonを介す普段の取得には関係しない。
          group = "wheel";
          mode = "0440";
        };
      };
    })
  ];
}
