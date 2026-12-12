/**
  Tailscaleに推移的に依存するユニットの名前を、実機の構成から集める。

  型: { lib, config } -> { disabled :: [ String ], unstartable :: [ String ] }

  テストVMはtailnetの認証ができないので、tailscaledはtailnetに繋がらない。
  tailnetを前提にするユニットは、テストVMでは何を確かめることもなく失敗するか、
  繋がるのを待ち続けるだけになる。

  # `unstartable`

  テストVMで起動しても意味の無いユニット。
  `tailscaled.service`から、以下を逆向きに辿って全て集めたもの。

  - `Requires=`か`BindsTo=`か`Requisite=`か`Wants=`で依存するユニット。
    `requiredBy`で逆から宣言したものも同じに扱う
  - 起動するtimerとpath

  秘密情報と違って`Wants=`も辿る。
  `tailscale-online.service`をtailnetに繋がるまで待つために`Wants=`と`After=`で引き込むユニットが多く、
  相手が無くても起動はするが、tailnetが無いので失敗するか待ち続けるだけになるからである。

  targetは辿らない。
  `multi-user.target`のように、Tailscaleと関係の無いユニットをまとめて引き込むものだからである。

  # `disabled`

  テストVMで無効化するユニット。
  `unstartable`の全てと、それを起動するsocketを集める。

  秘密情報と違って辿った先も全て無効化する。
  `Wants=`で依存するユニットは、相手を無効化してもsystemdが起動の対象から外さないからである。
  socketは起動する相手が無効化されていると起動を拒まれて失敗するので、一緒に無効化する。
*/
{ lib, config }:
let
  inherit (import ./unit-graph.nix { inherit lib config; }) socketsTriggering dependentsClosure;

  unstartable = dependentsClosure {
    roots = [ "tailscaled.service" ];
    keys = [
      "Requires="
      "BindsTo="
      "Requisite="
      "Wants="
    ];
    follows = name: !lib.hasSuffix ".target" name;
  };
  disabled = lib.unique (unstartable ++ socketsTriggering unstartable);
in
{
  disabled = lib.naturalSort disabled;
  unstartable = lib.naturalSort unstartable;
}
