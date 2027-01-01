# Home Assistant本体のパッケージと、依存するPythonのパッケージへの変更。
{ pkgs-unstable, ... }:
{
  # 上流は毎月新しい版を出して、前の月の版を直し続けない。
  # nixpkgsのメンテナもstableのチャンネルでの利用を勧めていないので、unstableから取る。
  containers.hass.config.services.home-assistant.package =
    (pkgs-unstable.home-assistant.override {
      packageOverrides = _final: prev: {
        # `bluetooth.nix`でホストのシステムバスに繋ぐためのもの。
        bluetooth-adapters = prev.bluetooth-adapters.overridePythonAttrs (old: {
          # D-Busの認証で自分のUIDを名乗らずに、
          # カーネルがソケットの相手として伝えるUIDをサーバに使わせる。
          # 名乗るのはコンテナの中のUIDで、ホストから見えるUIDとは違うので拒否される。
          patches = (old.patches or [ ]) ++ [ ./bluetooth-adapters-peer-uid.patch ];
        });
      };
    }).overrideAttrs
      {
        # nixpkgsのモジュールの既定のパッケージと同じ。
        # 全ての統合のテストは長くかかる。
        doInstallCheck = false;
      };
}
