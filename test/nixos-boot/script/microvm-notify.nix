# microVMからの通知を、ホストのsystemdが処理に遅れても取りこぼさないことを確認します。
# 取りこぼすと何が起きるかと直し方は、`nixos/host/seminar/microvm-notify.nix`に書いています。
#
# 取りこぼしはホストが混んでいる時にしか起きないので、待っているだけでは確かめられません。
# ホストのsystemdを止めて、確実に遅らせます。
#
# - PID 1のcgroupを凍結する
# - ゲストが通知を送る時にcloud-hypervisorが繋ぐソケットへ、同じように繋いで通知を1つ送る
# - 接続ごとに作られる中継の子プロセスが終わるのを待つ
# - 凍結を解く
#
# 通知を送ったプロセスが処理の時点でもう居ない中継だと、
# 凍結を解いた後のsystemdは宛先のユニットが分からずに通知を捨てます。
# microvm.nixのランナの元の中継がその形で、この確認は必ず失敗します。
#
# 送る通知は`ERRNO=`にします。
# 届いたことがユニットの`StatusErrno`に残り、ゲストが後から送る通知では上書きされません。
# `STATUS=`だと、ゲストのsystemdが実行中のジョブを知らせる通知で書き換えられることがあります。
# `StatusErrno`は表示に使われるだけなので、他のトピックの確認には影響しません。
#
# テストVMでも起動するmicroVMだけを見ます。
{
  lib,
  pkgs,
  config,
  startsInTestVm,
  ...
}:
let
  socat = lib.getExe pkgs.socat;
  initScope = "/sys/fs/cgroup/init.scope";
  # 届いたことを見分けるための値。errnoとして有効な範囲の数なら何でも構いません。
  probeErrno = "123";
  # 通知をvsockで受け取るmicroVMの名前。
  vmNames = lib.attrNames (
    lib.filterAttrs (
      name: vm: startsInTestVm name && vm.config.config.microvm.declaredRunner.supportsNotifySocket
    ) (config.microvm.vms or { })
  );
  # ゲストがvsockのポート8888へ繋ぐと、cloud-hypervisorがホストのこのソケットへ繋ぎます。
  notifySocket = name: "${config.microvm.stateDir}/${name}/notify.vsock_8888";
in
lib.concatMapStrings (
  name: # python
  ''
    machine.wait_for_unit("microvm@${name}.service")
    # 途中で失敗しても凍結したままにならないように、終了時に必ず解きます。
    # 凍結は書き込んだ時点では終わっていないので、凍結されたことを確かめてから通知を送ります。
    # 凍結できていないと、通知がすぐに処理されて何も確かめずに通ってしまいます。
    machine.succeed(
        "set -eu; "
        "trap 'echo 0 > ${initScope}/cgroup.freeze' EXIT; "
        "echo 1 > ${initScope}/cgroup.freeze; "
        "for _ in $(seq 100); do"
        " grep -qx 'frozen 1' ${initScope}/cgroup.events && break; sleep 0.1; "
        "done; "
        "grep -qx 'frozen 1' ${initScope}/cgroup.events; "
        "printf 'ERRNO=${probeErrno}' | ${socat} -u - UNIX-CONNECT:${notifySocket name}; "
        "sleep 1"
    )
    machine.wait_until_succeeds(
        "test \"$(systemctl show microvm@${name}.service --property=StatusErrno --value)\" = ${probeErrno}",
        timeout=60,
    )
  '') vmNames
