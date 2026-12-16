/**
  このtailnetのMagicDNSのsuffix。

  型: String

  `nixos/core/tailscale.nix`の`local.tailscale.tailnet`の既定値がこれを読む。
  NixOSモジュールからはそのオプション経由で参照すること。

  home-managerの設定はNixOSの`config`を読めないため、
  tailnet内の名前を組み立てる時に`localLib.tailnet`を直接読む。
  `lib/nix-caches.nix`のように`lib/`の中で値を組み立てるファイルも`config`を読めないので、
  このファイルを直接`import`する。
  オプションは読み取り専用で既定値がこれなので、どちらから読んでも値は食い違わない。
  同じ文字列を両方にリテラルで書くと、
  tailnetを移した時に片方だけが古いまま残る。
*/
"border-saurolophus.ts.net"
