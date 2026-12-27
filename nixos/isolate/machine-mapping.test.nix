# `machineAddresses`に掛けている検査が、
# 壊れた宣言で落ちて、正しい宣言では落ちないことを確かめる。
#
# 実機の宣言は正しいので、
# 検査が働かなくなっても評価は通ったまま気付けない。
{ lib, localLib }:
let
  stub = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
      # NATの設定を受けるだけ。
      networking = lib.mkOption {
        type = lib.types.anything;
        default = { };
      };
    };
  };
  evaluate =
    machineAddresses:
    (lib.evalModules {
      specialArgs = { inherit localLib; };
      modules = [
        ./machine-mapping.nix
        # `machine-mapping.nix`が受け取る`machineAddress4`を渡す。
        ./machine-address4.nix
        # `machine-address4.nix`が受け取る`machineGetaddrinfoLabel`を渡す。
        ../core/machine-getaddrinfo-label.nix
        stub
        { inherit machineAddresses; }
      ];
    }).config;
  failures =
    machineAddresses:
    map (a: a.message) (lib.filter (a: !a.assertion) (evaluate machineAddresses).assertions);
  failsOnlyWith = fragment: result: lib.length result == 1 && lib.hasInfix fragment (lib.head result);

  # `kept`はどの検査でもそのまま残し、`replaced`を検査ごとに壊した宣言へ差し替える。
  valid = {
    kept = {
      host6 = "fdf2:a855:5a3f:100::10";
      guest6 = "fdf2:a855:5a3f:100::11";
    };
    replaced = {
      host6 = "fdf2:a855:5a3f:100::20";
      guest6 = "fdf2:a855:5a3f:100::21";
    };
  };
  withReplaced = replaced: valid // { inherit replaced; };

  addresses =
    (evaluate (withReplaced {
      host6 = "fdf2:a855:5a3f:100::20";
      guest6 = "fdf2:a855:5a3f:100::21";
      ipv4 = false;
    })).machineAddresses;

  validResult = failures valid;
  duplicateResult = failures (withReplaced {
    host6 = "fdf2:a855:5a3f:100::20";
    # `kept.guest6`の`fdf2:a855:5a3f:100::11`と同じアドレスを省略せずに書いたもの。
    guest6 = "fdf2:a855:5a3f:100:0:0:0:11";
  });
  malformedResult = failures (withReplaced {
    host6 = "fdf2:a855:5a3f:100::20";
    guest6 = "fdf2:a855:5a3f:100::1a";
  });
  # 重複の検査は読めないアドレスを揃えずにそのまま比べるので、そちらも巻き込まれない。
  unparsableResult = failures (withReplaced {
    host6 = "fdf2:a855:5a3f:100::20";
    guest6 = "fdf2::g";
  });
in
assert lib.assertMsg (
  validResult == [ ]
) "正しい宣言で検査が落ちました: ${lib.concatStringsSep "; " validResult}";
assert lib.assertMsg (failsOnlyWith "must be unique" duplicateResult)
  "書き方だけが違う同じアドレスを重複として扱いません: ${lib.concatStringsSep "; " duplicateResult}";
assert lib.assertMsg (failsOnlyWith "must be written as" malformedResult)
  "IPv4を導けない形のアドレスを止めません: ${lib.concatStringsSep "; " malformedResult}";
assert lib.assertMsg (failsOnlyWith "must be written as" unparsableResult)
  "IPv6として読めないアドレスを形の検査だけで止めません: ${lib.concatStringsSep "; " unparsableResult}";
# 何も書かないマシンがIPv4を持たなくなると、
# 評価は通ったままIPv4でしか繋がらない宛先へ出られなくなる。
assert lib.assertMsg (
  addresses.kept.host4 == "192.168.100.10" && addresses.kept.guest4 == "192.168.100.11"
) "何も書かないマシンがIPv4を持っていません: ${builtins.toJSON addresses.kept}";
assert lib.assertMsg (
  addresses.replaced.host4 == null && addresses.replaced.guest4 == null
) "`ipv4`を切ったマシンがIPv4を持っています: ${builtins.toJSON addresses.replaced}";
true
