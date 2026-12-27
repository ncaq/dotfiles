# Home Assistant本体のパッケージと、依存するPythonのパッケージへの変更。
{ lib, pkgs-unstable, ... }:
{
  # 上流は毎月新しい版を出して、前の月の版を直し続けない。
  # nixpkgsのメンテナもstableのチャンネルでの利用を勧めていないので、unstableから取る。
  containers.hass.config.services.home-assistant.package =
    (pkgs-unstable.home-assistant.override {
      packageOverrides =
        _final: prev:
        {
          # `bluetooth.nix`でホストのシステムバスに繋ぐためのもの。
          bluetooth-adapters = prev.bluetooth-adapters.overridePythonAttrs (old: {
            # D-Busの認証で自分のUIDを名乗らずに、
            # カーネルがソケットの相手として伝えるUIDをサーバに使わせる。
            # 名乗るのはコンテナの中のUIDで、ホストから見えるUIDとは違うので拒否される。
            patches = (old.patches or [ ]) ++ [ ./bluetooth-adapters-peer-uid.patch ];
          });
          # `mcp_server`の統合が使う。
          # テストが警告をエラーとして扱うので、pytest-asyncioの非推奨の警告でビルドが失敗する。
          # 以下の修正が入ったnixpkgsになれば要らない。
          # https://github.com/NixOS/nixpkgs/pull/607301
          aiohttp-sse = prev.aiohttp-sse.overridePythonAttrs {
            pytestFlags = [ "-oasyncio_default_fixture_loop_scope=function" ];
          };
        }
        # `roborock`と`switchbot_cloud`の統合が使う。
        # 上流は`pycryptodome`の4未満を求めるが、nixpkgsには4系しか無く、
        # バージョンの検査でビルドが失敗する。
        # 使っているのはAESだけで、4系でも上流のテストが通る。
        //
          lib.genAttrs
            [
              "python-roborock"
              "switchbot-api"
            ]
            (
              name:
              prev.${name}.overridePythonAttrs {
                pythonRelaxDeps = [ "pycryptodome" ];
              }
            );
    }).overrideAttrs
      {
        # nixpkgsのモジュールの既定のパッケージと同じ。
        # 全ての統合のテストは長くかかる。
        doInstallCheck = false;
      };
}
