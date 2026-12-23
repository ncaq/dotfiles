{
  lib,
  pkgs,
  config,
  isWSL,
  osConfig ? null,
  inputs,
  localLib,
  ...
}:
let
  # NixOSの外と、CPUモデルが登録されていないホストでは`null`になり、
  # CPUモデル向けの最適化のoverlayを使いません。
  cpuTarget = osConfig.local.cpuTarget or null;
  extraOverlays = lib.optional (cpuTarget != null) (localLib.cpuOptimizedOverlay cpuTarget);
  # `programs.emacs.enable`を使うとhome-managerが`emacsWithPackages`で二重ラップし、
  # `.emacs.d/flake.nix`の`extraEmacsPackages`でリンクしたバイナリが消えるため、
  # `.emacs.d`由来の定義を`services.emacs`や`home.packages`で参照するようにします。
  emacsPackage = inputs.dot-emacs.lib.mkEmacs {
    inherit (pkgs.stdenv.hostPlatform) system;
    # WSLgはWaylandで動くので、WSLではpgtk版にします。
    # XWaylandを経由する既定のEmacsでも動きますが、Waylandで動かす方が少し動作が良いです。
    # ネイティブのLinuxではXMonadでX11を使っているので既定のEmacsにします。
    basePackage = if isWSL then pkgs.emacs-pgtk else pkgs.emacs;
    # `cpu-optimized-overlay`を`mkEmacs`に渡してEmacs本体まで最適化を反映します。
    # `nixpkgs.overlays`の設定はdot-emacs flake内部のpkgsには伝播しないため、
    # ここで明示的にoverlayを連結する必要があります。
    inherit extraOverlays;
  };
in
{
  services = {
    emacs = {
      enable = true;
      package = emacsPackage;
      client = {
        enable = true;
        arguments = [
          "--reuse-frame"
          "--alternate-editor=emacs"
        ];
      };
      defaultEditor = true;
    };
  };

  programs = {
    # Emacsの設定はNix言語よりEmacs Lispで書く方が楽なので、
    # `.emacs.d`にEmacs Lispで直接書きます。
    # すぐ反映できるように、`git clone`したものを直接参照します。
    # `inputs.dot-emacs`は外部の依存ライブラリなどをNixで解決するためだけに使います。
    git-repo-subscribe.repositories.dot-emacs = {
      url = "https://github.com/ncaq/.emacs.d.git";
      path = "${config.home.homeDirectory}/.emacs.d";
    };
  };

  home.packages = [ emacsPackage ];
}
