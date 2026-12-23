# microVMからの通知を、ホストのsystemdが処理に遅れても取りこぼさないことを確認します。
# 取りこぼすと何が起きるかと直し方は、`nixos/microvm/notify.nix`に書いています。
{
  lib,
  pkgs,
  config,
  startsInTestVm,
  ...
}:
let
  initScope = "/sys/fs/cgroup/init.scope";
  # 送る通知は`ERRNO=`にします。
  # 届いたことがユニットの`StatusErrno`に残り、ゲストが後から送る通知では上書きされません。
  # `STATUS=`だと、ゲストのsystemdが実行中のジョブを知らせる通知で書き換えられることがあります。
  # `StatusErrno`は表示に使われるだけなので、他のトピックの確認には影響しません。
  #
  # 値はerrnoとして有効な範囲の数なら何でも構いません。
  probeErrno = "123";
  # 上の値と違えば何でも構いません。
  restartErrno = "124";
  # テストVMでも起動して、通知をvsockで受け取るmicroVMだけを見ます。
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

  # 取りこぼしはホストが混んでいる時にしか起きないので、待っているだけでは確かめられません。
  # PID 1を凍結して確実に遅らせ、その間に通知を1つ送り、
  # 中継の子プロセスが回収されてから凍結を解きます。
  #
  # 通知を送ったプロセスが処理の時点でもう居ない中継だと、
  # 凍結を解いた後のsystemdは宛先のユニットが分からずに通知を捨てます。
  # microvm.nixのランナの元の中継がその形で、この確認は必ず失敗します。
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
      # 固定の時間は使いません。
      # 混んでいて子プロセスが残っているうちに凍結を解くと、
      # systemdが宛先を引けてしまい、元の中継でも通知が届いて確認が通るためです。
      # 終了しただけのゾンビもまだ`/proc/<PID>/cgroup`を読めるので、親に回収されるまで待ちます。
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
if vmNames == [ ] then
  null
else
  {
    notify_sockets = lib.genAttrs vmNames notifySocket;
    notify_while_frozen = lib.getExe notifyWhileFrozen;
    kill_relay = lib.getExe killRelay;
    send_notify = lib.getExe sendNotify;
    probe_errno = probeErrno;
    restart_errno = restartErrno;
  }
