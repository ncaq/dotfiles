# microVMからの通知を、ホストのsystemdが処理に遅れても取りこぼさないことを確認します。
# 取りこぼすと何が起きるかと直し方は、`nixos/host/seminar/microvm-notify.nix`に書いています。
#
# 取りこぼしはホストが混んでいる時にしか起きないので、待っているだけでは確かめられません。
# ホストのsystemdを止めて、確実に遅らせます。
#
# - PID 1のcgroupを凍結する
# - ゲストが通知を送る時にcloud-hypervisorが繋ぐソケットへ、同じように繋いで通知を1つ送る
# - 接続ごとに作られる中継の子プロセスが、終了して回収されるのを待つ
# - 凍結を解く
#
# 通知を送ったプロセスが処理の時点でもう居ない中継だと、
# 凍結を解いた後のsystemdは宛先のユニットが分からずに通知を捨てます。
# microvm.nixのランナの元の中継がその形で、この確認は必ず失敗します。
#
# 子プロセスを待つのに固定の時間は使いません。
# 混んでいて子プロセスが残っているうちに凍結を解くと、
# systemdが宛先を引けてしまい、元の中継でも通知が届いて確認が通るためです。
# 終了しただけのゾンビもまだ`/proc/<PID>/cgroup`を読めるので、親に回収されるまで待ちます。
#
# 送る通知は`ERRNO=`にします。
# 届いたことがユニットの`StatusErrno`に残り、ゲストが後から送る通知では上書きされません。
# `STATUS=`だと、ゲストのsystemdが実行中のジョブを知らせる通知で書き換えられることがあります。
# `StatusErrno`は表示に使われるだけなので、他のトピックの確認には影響しません。
#
# 続けて、ホストのsystemdへ通知を送っている常駐のsocatを止めても、
# その後の通知が届くことを確認します。
# 送る役を1つのプロセスに集めているので、
# そのプロセスが終了したままになると、VMが動いている間の通知が全て届かなくなります。
# 止めた直後の通知は失われて構わないので、届くまで送り直します。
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
  initScope = "/sys/fs/cgroup/init.scope";
  # 届いたことを見分けるための値。errnoとして有効な範囲の数なら何でも構いません。
  probeErrno = "123";
  # 常駐のsocatを止めた後に送る通知の値。上の値と違えば何でも構いません。
  restartErrno = "124";
  # 通知をvsockで受け取るmicroVMの名前。
  vmNames = lib.attrNames (
    lib.filterAttrs (
      name: vm: startsInTestVm name && vm.config.config.microvm.declaredRunner.supportsNotifySocket
    ) (config.microvm.vms or { })
  );
  # ゲストがvsockのポート8888へ繋ぐと、cloud-hypervisorがホストのこのソケットへ繋ぎます。
  notifySocket = name: "${config.microvm.stateDir}/${name}/notify.vsock_8888";

  # ゲストが通知を送る時と同じように、ソケットへ繋いで通知を1つ送ります。
  # ゲストのsystemdと同じく、送信側を閉じてから、中継が接続を閉じるまで待って戻ります。
  # `-t`は待つ時間の上限で、中継が閉じればすぐに戻ります。
  sendNotify = pkgs.writeShellApplication {
    name = "microvm-notify-send";
    runtimeInputs = [ pkgs.socat ];
    text = ''
      socket=$1
      message=$2
      printf '%s' "$message" | socat -t 30 - "UNIX-CONNECT:$socket"
    '';
  };

  # PID 1を凍結している間に通知を1つ送り、中継の子プロセスが回収されてから凍結を解きます。
  notifyWhileFrozen = pkgs.writeShellApplication {
    name = "microvm-notify-while-frozen";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.procps
      pkgs.systemd
      sendNotify
    ];
    text = ''
      unit=$1
      socket=$2
      message=$3

      # 接続を待ち受けているsocatは、ユニットのメインのプロセスの子です。
      # `systemctl`はPID 1に問い合わせるので、凍結する前に調べます。
      main_pid=$(systemctl show "$unit" --property=MainPID --value)
      listener=$(pgrep --parent "$main_pid" --full 'UNIX-LISTEN:notify.vsock_8888')

      # 途中で失敗しても凍結したままにならないように、終了時に必ず解きます。
      thaw() {
        echo 0 > ${initScope}/cgroup.freeze
      }
      trap thaw EXIT

      # 凍結は書き込んだ時点では終わっていないので、凍結されたことを確かめてから通知を送ります。
      # 凍結できていないと、通知がすぐに処理されて何も確かめずに通ってしまいます。
      echo 1 > ${initScope}/cgroup.freeze
      for _ in {1..100}; do
        if grep --quiet --line-regexp 'frozen 1' ${initScope}/cgroup.events; then
          break
        fi
        sleep 0.1
      done
      grep --quiet --line-regexp 'frozen 1' ${initScope}/cgroup.events

      microvm-notify-send "$socket" "$message"

      # 接続ごとの子プロセスが、待ち受けているsocatに回収されるのを待ちます。
      for _ in {1..100}; do
        if ! pgrep --parent "$listener" > /dev/null; then
          break
        fi
        sleep 0.1
      done
      if pgrep --parent "$listener" > /dev/null; then
        echo "中継の子プロセスが終了しません" >&2
        exit 1
      fi
    '';
  };

  # ホストのsystemdへ通知を送っている常駐のsocatを止めます。
  # ユニットのcgroupのプロセスから、データグラムを受け取る側のsocatを探します。
  killRelay = pkgs.writeShellApplication {
    name = "microvm-notify-kill-relay";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.systemd
    ];
    text = ''
      unit=$1

      cgroup=$(systemctl show "$unit" --property=ControlGroup --value)
      killed=0
      while read -r pid; do
        if tr '\0' ' ' < "/proc/$pid/cmdline" | grep --quiet --fixed-strings 'UNIX-RECV:'; then
          kill "$pid"
          killed=1
        fi
      done < "/sys/fs/cgroup$cgroup/cgroup.procs"
      if [ "$killed" != 1 ]; then
        echo "常駐のsocatが見つかりません" >&2
        exit 1
      fi
    '';
  };
in
# 対象のmicroVMが無い時はスクリプトを空のままにして、トピックごと省かせる。
lib.optionalString (vmNames != [ ]) ''
  import datetime
''
+ lib.concatMapStrings (
  name: # python
  ''
    machine.wait_for_unit("microvm@${name}.service")
    machine.succeed(
        "${lib.getExe notifyWhileFrozen} microvm@${name}.service ${notifySocket name} ERRNO=${probeErrno}"
    )
    machine.wait_until_succeeds(
        "test \"$(systemctl show microvm@${name}.service --property=StatusErrno --value)\" = ${probeErrno}",
        timeout=datetime.timedelta(seconds=60),
    )
    machine.succeed("${lib.getExe killRelay} microvm@${name}.service")
    machine.wait_until_succeeds(
        "${lib.getExe sendNotify} ${notifySocket name} ERRNO=${restartErrno}"
        " && test \"$(systemctl show microvm@${name}.service --property=StatusErrno --value)\" = ${restartErrno}",
        timeout=datetime.timedelta(seconds=60),
    )
  '') vmNames
