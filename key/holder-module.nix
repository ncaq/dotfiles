/**
  自分がどの鍵の持ち主(holder)かを決めて、持っている鍵とその能力を読めるようにするモジュール。

  型: Module

  `flake.nix`が、NixOSとhome-managerの全ての構成へ同じものを読み込ませる。
  鍵はhome-managerのgitやgpgの設定だけでなくNixOSのgpg-vaultも使い、
  home-managerのモジュールからはNixOSのオプションを読めないので、
  両方の構成に同じ名前のオプションが要る。
  オプションの定義は1か所にまとめて、
  名前を決める部分だけを各構成に置く。

  - `local.keyHolder.name`: `holders.json`のholderの名前。
    `null`はholderが決まっていない環境で、鍵を1つも持っていないものとして扱う
  - `local.keyHolder.keys`: 持っている鍵の一覧。読み取り専用
  - `local.keyHolder.capabilities`: 持っている鍵の能力の論理和。読み取り専用
  - `local.keyHolder.signerFor`: メールアドレスから、そのアドレスとして署名する時に使う鍵を引く関数。読み取り専用。
    署名の能力だけで判断すると、別の証明書の鍵を持つ環境で持っていない鍵を指してしまうため。
    どの証明書のユーザIDにも無いアドレスは書き間違いとして評価を止める
  - `local.keyHolder.keysByHolder`: `holders.json`の全てのholderの名前から、持っている鍵の一覧を引く。読み取り専用。
    他の環境からの接続や署名を受け入れる側が、受け入れるholderを名前で選んで使う。
    鍵の能力だけで受け入れると、
    能力の付いた鍵を誤って配った環境まで受け入れてしまい、
    受け入れ先ごとに絞ることもできないため

  ```nix
  lib.mkIf config.local.keyHolder.capabilities.encrypt { ... }
  ```

  # 名前の決め方

  - NixOSのホストは`nixos/core/key-holder.nix`が`networking.hostName`にして、
    そのホストのhome-managerにも同じ名前を渡す
  - Nix-on-Droidは`nix-on-droid/default.nix`が固定の名前にする。
    端末の名前を中から読めず、
    今は端末ごとに区別する必要も薄いので、全ての端末で1つにまとめている
  - 他のhome-managerの構成は、その構成の側で名前を静的に書く。
    書かなければ`null`になり、安全側に倒れる

  # 名前があるのに`holders.json`に載っていない時

  鍵を持っていないものとして扱った上で、warningを出す。
  ホストを足して`holders.json`を書き忘れても気付けるように。
  鍵を持たない環境なら`null`にすればwarningは出ない。
*/
{ config, lib, ... }:
let
  cfg = config.local.keyHolder;
  inherit (cfg) holders;
in
{
  options.local.keyHolder = {
    holders = lib.mkOption {
      type = lib.types.raw;
      internal = true;
      default = import ./holders.nix;
      defaultText = lib.literalExpression "import ./holders.nix";
      description = ''
        holderの表。`mk-holders.nix`が返す形。
        テストで架空の証明書から作ったものに差し替えるためだけにある。
        差し替えれば既定値は評価されないので、実際の鍵を読まない。
      '';
    };
    name = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        `key/holders.json`のholderの名前。
        `null`は鍵を1つも持っていない環境。
      '';
    };
    keys = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      readOnly = true;
      description = ''
        持っている鍵の一覧。
        要素は公開鍵のJSONの`primaryKey`か`subkeys`の要素そのもの。
        失効した鍵は含まない。
      '';
    };
    capabilities = lib.mkOption {
      type = lib.types.attrsOf lib.types.bool;
      readOnly = true;
      description = ''
        持っている鍵の能力の論理和。
        `certify`と`sign`と`encrypt`と`authenticate`の真偽値。
      '';
    };
    signerFor = lib.mkOption {
      type = lib.types.raw;
      readOnly = true;
      description = ''
        メールアドレスを受け取り、そのアドレスとして署名する時に使う鍵を返す関数。
        `{ primaryKey, key }`か、該当する鍵を持っていなければ`null`。
        どの証明書のユーザIDにも無いアドレスを渡すと、
        `null`を返さずに書き間違いとして評価を止める。
        アドレスは正規化せずに比べるので、大文字小文字だけが違うアドレスも止まる。
      '';
    };
    keysByHolder = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.attrs);
      readOnly = true;
      description = ''
        `key/holders.json`の全てのholderの名前から、持っている鍵の一覧を引く。
        値の形は`keys`と同じで、失効した鍵は含まない。
      '';
    };
  };

  config = {
    local.keyHolder = {
      keys = holders.keysOf cfg.name;
      capabilities = holders.capabilitiesOf cfg.name;
      signerFor = holders.signerFor cfg.name;
      keysByHolder = lib.genAttrs holders.holderNames holders.keysOf;
    };
    warnings = lib.optional (cfg.name != null && !(lib.elem cfg.name holders.holderNames)) ''
      `local.keyHolder.name`の`${cfg.name}`は`key/holders.json`に載っていないので、鍵を1つも持っていないものとして扱います。
      鍵を持たない環境なら`null`にしてください。
    '';
  };
}
