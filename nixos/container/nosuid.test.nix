# `nosuid.nix`の検査が、`nosuid`の無いマウントの上のディレクトリで落ちて、
# 正しい宣言では落ちないことを確かめる。
#
# 実機の宣言は正しいので、
# 検査が働かなくなっても評価は通ったまま気付けない。
{ lib }:
let
  stub = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
      containers = lib.mkOption {
        type = lib.types.attrsOf lib.types.unspecified;
        default = { };
      };
      fileSystems = lib.mkOption { type = lib.types.attrsOf (lib.types.attrsOf lib.types.unspecified); };
    };
  };
  failures =
    { containers, fileSystems }:
    map (a: a.message) (
      lib.filter (a: !a.assertion)
        (lib.evalModules {
          modules = [
            ./nosuid.nix
            stub
            { inherit containers fileSystems; }
          ];
        }).config.assertions
    );

  bindMount = hostPath: isReadOnly: { inherit hostPath isReadOnly; };
  service = {
    flake = null;
    # サービスのコンテナの残すディレクトリは見ない。
    local.idmapBindMounts."/var/lib/service" = bindMount "/var/lib/service" false;
  };
  guest = {
    flake = "github:example/example";
    local.idmapBindMounts = {
      "/home" = bindMount "/var/lib/guest/state/home" false;
      # 書き込めないものは見ない。
      "/shared" = bindMount "/srv/shared" true;
    };
  };

  nosuid.options = [ "nosuid" ];
  root."/".options = [ "noatime" ];
  perContainer = lib.genAttrs [
    "/nix/var/nix/profiles/per-container"
    "/nix/var/nix/gcroots/per-container"
  ] (_: nosuid);

  valid = failures {
    containers = { inherit service guest; };
    fileSystems = root // perContainer // { "/var/lib/guest" = nosuid; };
  };
  withoutPerContainer = failures {
    containers = { inherit service; };
    fileSystems = root;
  };
  # 似た名前の別のディレクトリのマウントは、覆っていることにならない。
  guestOnSimilarName = failures {
    containers = { inherit guest; };
    fileSystems = root // perContainer // { "/var/lib/gue" = nosuid; };
  };
  # 外側のマウントが`nosuid`でも、内側に付いていないマウントがあればそちらが効く。
  guestOnInnerMount = failures {
    containers = { inherit guest; };
    fileSystems =
      root
      // perContainer
      // {
        "/var/lib/guest" = nosuid;
        "/var/lib/guest/state".options = [ "noatime" ];
      };
  };
  withoutContainer = failures {
    containers = { };
    fileSystems = root;
  };
  failsWith = fragment: result: lib.length result == 1 && lib.hasInfix fragment (lib.head result);
in
assert lib.assertMsg (valid == [ ]) "正しい宣言で検査が落ちました: ${toString valid}";
assert lib.assertMsg
  (failsWith "/nix/var/nix/profiles/per-container, /nix/var/nix/gcroots/per-container" withoutPerContainer)
  "プロファイルのディレクトリに`nosuid`が無くても止めません";
assert lib.assertMsg (failsWith "/var/lib/guest/state/home" guestOnSimilarName)
  "名前の似たマウントを、覆っていることにしています";
assert lib.assertMsg (failsWith "/var/lib/guest/state/home" guestOnInnerMount)
  "内側のマウントではなく、外側のマウントを見ています";
assert lib.assertMsg (withoutContainer == [ ]) "コンテナの無いホストで検査が落ちました: ${toString withoutContainer}";
true
