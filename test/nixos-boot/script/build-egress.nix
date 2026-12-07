# Nixのビルドのプロセスの出口を絞るルール(`nixos/host/seminar/github-runner/build-egress.nix`)が、
# 実際に読み込まれていて、効いていることを確認します。
# テーブルが消えても残りのルールセットは問題なく読み込まれるので、この境界は静かに消えます。
# 消えると、CIのジョブがホストのnix-daemonにビルドさせて、
# 自宅LANやtailnetやホスト自身へ届くようになります。
#
# 以下を見ます。
#
# - 絞っているUIDの範囲が、実機のNixがビルドへ割り当てる範囲と同じであること。
#   範囲はNixの既定値を写しているので、Nixが既定値を変えると何にも一致しなくなります
# - その範囲のUIDのプロセスが、ホスト自身へ繋げないこと。
#   閉じたポートへ繋ぐので、絞られていなくても接続は失敗します。
#   落としたことはルールのカウンタで確かめます
# - その範囲のUIDのプロセスが、systemd-resolvedのスタブへは繋げること。
#   ここが塞がると、fixed-output derivationが名前を引けなくなります
#
# オプションを持たないホストでは何もしません。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  nc = lib.getExe pkgs.netcat;
  setpriv = lib.getExe' pkgs.util-linux "setpriv";
  uids = config.local.nixBuildUids or null;
in
lib.optionalString (uids != null) # python
  ''
    machine.wait_for_unit("nftables.service")
    build_table = "${config.networking.nftables.tables.nix-build-egress.name}"

    def nix_setting(name):
        # 名前を指定すると、値だけの1行を出します。
        return int(machine.succeed(f"nix config show {name}").strip())

    start_id = nix_setting("start-id")
    id_count = nix_setting("id-count")
    assert start_id == ${toString uids.first}, start_id
    assert start_id + id_count - 1 == ${toString uids.last}, (start_id, id_count)
    build_output = machine.succeed(f"${nft} list chain inet {build_table} output")
    assert "skuid ${toString uids.first}-${toString uids.last} jump build" in build_output, build_output

    as_build_user = "${setpriv} --reuid=${toString uids.first} --regid=${toString uids.first} --clear-groups"

    def dropped_to_host():
        build = machine.succeed(f"${nft} list chain inet {build_table} build")
        rule = next(line for line in build.splitlines() if "fib daddr type local" in line)
        tokens = rule.split()
        assert "drop" in tokens, rule
        return int(tokens[tokens.index("packets") + 1])

    dropped_before = dropped_to_host()
    machine.fail(f"{as_build_user} ${nc} -z -w 2 127.0.0.1 9")
    assert dropped_to_host() > dropped_before, machine.succeed(
        f"${nft} list chain inet {build_table} build"
    )

    machine.wait_for_unit("systemd-resolved.service")
    machine.succeed(f"{as_build_user} ${nc} -z -w 5 127.0.0.53 53")
  ''
