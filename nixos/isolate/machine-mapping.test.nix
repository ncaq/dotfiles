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
      local.machineEgress = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
    };
  };
  failures =
    { machineAddresses, machineEgress }:
    let
      evaluated = lib.evalModules {
        specialArgs = { inherit localLib; };
        modules = [
          ./machine-mapping.nix
          # `machine-mapping.nix`が受け取る`machineAddress4`を渡す。
          ./machine-address4.nix
          stub
          {
            inherit machineAddresses;
            local.machineEgress = machineEgress;
          }
        ];
      };
    in
    map (a: a.message) (lib.filter (a: !a.assertion) evaluated.config.assertions);
  failsOnlyWith = fragment: result: lib.length result == 1 && lib.hasInfix fragment (lib.head result);

  valid = {
    machineAddresses = {
      outside = {
        host6 = "fdf2:a855:5a3f:100::10";
        guest6 = "fdf2:a855:5a3f:100::11";
        ipv4 = true;
      };
      inside = {
        host6 = "fdf2:a855:5a3f:100::20";
        guest6 = "fdf2:a855:5a3f:100::21";
      };
    };
    machineEgress = {
      outside.internet = true;
    };
  };
  withInside =
    inside:
    valid
    // {
      machineAddresses = valid.machineAddresses // {
        inherit inside;
      };
    };

  validResult = failures valid;
  duplicateResult = failures (withInside {
    host6 = "fdf2:a855:5a3f:100::20";
    # `outside.guest6`の`fdf2:a855:5a3f:100::11`と同じアドレスを省略せずに書いたもの。
    guest6 = "fdf2:a855:5a3f:100:0:0:0:11";
  });
  malformedResult = failures (withInside {
    host6 = "fdf2:a855:5a3f:100::20";
    guest6 = "fdf2:a855:5a3f:100::1a";
  });
  # 重複の検査は読めないアドレスを揃えずにそのまま比べるので、そちらも巻き込まれない。
  unparsableResult = failures (withInside {
    host6 = "fdf2:a855:5a3f:100::20";
    guest6 = "fdf2::g";
  });
  ipv4WithoutInternetResult = failures (
    valid
    // {
      machineEgress = { };
    }
  );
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
assert lib.assertMsg (failsOnlyWith "IPv4 is only for" ipv4WithoutInternetResult)
  "インターネットへ出ないマシンのIPv4を止めません: ${lib.concatStringsSep "; " ipv4WithoutInternetResult}";
true
