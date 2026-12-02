# 全てのmicroVMのファイアウォールのバックエンドを、ホストと同じnftablesにします。
# ホストの分と、nftablesを前提にした書き方の注意は`nixos/native-linux/nftables.nix`に書いています。
#
# 揃えておくと、microVMの中のルールもホストと同じ言語と同じ設定項目で書けます。
#
# 起動も速くなります。
# 既定のiptablesのバックエンドは、
# ルールを1つ入れるたびに`iptables`や`ip6tables`を起動するシェルスクリプトです。
# プロセスの起動が数十回続くので、mcp-nixosでは起動の中で最も長い待ちになっていて、
# 実機でもユーザ空間の起動の4.1秒のうち2.1秒を占めていました。
# nftablesはルールセット全体を1回の`nft -f`で読み込みます。
#
# ファイアウォールを切っているランナのVMでは、読み込むルールが無いので通信の扱いは変わりません。
# 増えるのは、空のルールセットを読み込むユニットと`nft`コマンドだけです。
# 後からルールを足す時に、最初からnftablesで書けます。
#
# nftablesのモジュールは`ip_tables`カーネルモジュールを読み込み禁止にします。
# NixOSの`iptables`コマンドはnf_tablesを使うiptables-nftなので、
# ランナのジョブが`iptables`を呼んでも影響しません。
#
# コンテナの分と別のファイルにしているのは、
# `microvm.vms`のオプションがmicroVMのホストモジュールを取り込んだホストにしか無いためです。
{ lib, ... }:
{
  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.config.networking.nftables.enable = true;
      }
    );
  };
}
