# microVMの起動完了の通知を、ホストのsystemdが取りこぼさないようにします。
#
# cloud-hypervisorのmicroVMは、ゲストのsystemdが起動を終えると`READY=1`をvsockで送ります。
# ホスト側ではmicrovm.nixのランナが起動したsocatがそれを受けて、
# ホストのsystemdの通知ソケットへ転送します。
# ホストの`microvm@<名前>.service`は`Type=notify`なので、この通知が届くまで起動中のままです。
#
# microvm.nixのsocatは接続ごとに子プロセスを作り、その子が通知を転送してすぐに終了します。
# ホストのsystemdは、通知を送ってきたPIDの`/proc/<PID>/cgroup`を読んで宛先のユニットを決めるので、
# 通知を処理する時点で子プロセスがもう居ないと宛先が分からず、デバッグログだけを残して通知を捨てます。
# ゲストのsystemdは`READY=1`を送り直しません。
# 捨てられるとホストのユニットは起動中のまま`microvm.host.startupTimeout`の150秒を待って、
# 起動を終えて動いているVMを強制終了して起動し直します。
#
# ホストが空いていればsystemdがすぐに処理するので間に合いますが、混んでいると間に合いません。
# GitHub ActionsのランナをmicroVMで動かしていた頃は、
# 実機でも、12秒で起動を終えたランナのVMが起動から150秒後に強制終了されることがありました。
# その頃のCIのブートテストはランナのVMの中のテストVMでmicroVMを起動していたのでさらに間に合いにくく、
# `machine-ipv6`のトピックが`microvm@mcp-nixos.service`を待ったままタイムアウトしていたのもこれです。
# 手元でテストVMのCPUを絞ると、3回に1回ほどの割合で再現しました。
#
# ホストのsystemdへ通知を送る役を、VMが動いている間ずっと居る1つのsocatに固定します。
# 接続ごとの子プロセスは、通知をそのsocatへ渡すだけにします。
# 送り主がずっと居るので、ホストのsystemdがどれだけ遅れて処理しても宛先が分かります。
#
# 接続ごとに`systemd-notify`を起動して、
# ホストのsystemdが処理し終えるまで待たせる形も試しましたが、採りませんでした。
# 通知のたびにプロセスを起動する分だけ高負荷の時にゲストの起動が1割ほど遅くなり、
# socatの`nofork`と組み合わせた形ではゲストからの接続が切れて通知を失うことがありました。
#
# ランナの起動スクリプトはオプションでは差し替えられないので、
# 生成されたスクリプトのsocatの行を置き換えます。
# `--replace-fail`なので、上流がこの行を変えるとビルドが失敗します。
# その時は、上流で直っていてこのファイルが要らなくなっていないかを確かめてください。
# socatが転送の直後に終了するようになったのは次の変更からです。
# https://github.com/microvm-nix/microvm.nix/pull/568
#
# コンテナの分が無いのは、
# コンテナのsystemdはnspawnへ通知して、ずっと居るnspawn自身がホストへ伝えるので、この問題が無いためです。
{ lib, ... }:
let
  notifyRelay =
    { config, pkgs, ... }:
    let
      # 上流のスクリプトと同じ書き方でパスを作って、置き換える行に一致させる。
      socat = "${pkgs.socat}/bin/socat";
      rm = lib.getExe' pkgs.coreutils "rm";
      sleep = lib.getExe' pkgs.coreutils "sleep";
      # 常駐するsocatが通知を受け取るデータグラムのソケット。
      # 上流のソケットと同じく、VMの作業ディレクトリに置く。
      relaySocket = "notify-relay.sock";
      # 差し替える前の、上流が作ったままのランナ。
      upstreamRunner = config.microvm.runner.cloud-hypervisor;

      # 上流の起動スクリプトにある、置き換える行。
      upstreamRelay = "${socat} -t0 -T0.2 UNIX-LISTEN:notify.vsock_8888,fork UNIX-SENDTO:$NOTIFY_SOCKET &";

      # 置き換えた後の中継。起動スクリプトの中に入る。
      #
      # 常駐するsocatは、受け取ったデータグラムを1つずつそのままホストのsystemdへ送る。
      # 送る役を1つに集めているので、終了したままになると以後の通知が全て届かなくなる。
      # socatは送信のエラーでも終了するので、終了したら起動し直す。
      # bindに失敗し続ける時に空回りしないように、起動し直す前に少し待つ。
      #
      # 接続ごとの子プロセスが最初の通知を渡す前にソケットができているように、できるのを待つ。
      # 前回の起動のソケットが残っていると待たずに進んでしまうので、先に消す。
      # 10秒待ってもできなければ起動を失敗させて、ユニットの`Restart=`に任せる。
      relay = lib.removeSuffix "\n" ''
        ${rm} -f ${relaySocket}
        while :; do
          status=0
          ${socat} -u UNIX-RECV:${relaySocket},unlink-early UNIX-SENDTO:$NOTIFY_SOCKET || status=$?
          echo "通知をホストへ送るsocatが終了コード''${status}で終了したので、起動し直します" >&2
          ${sleep} 0.1
        done &
        for ((i = 0; i < 100; i++)); do
          if [ -S ${relaySocket} ]; then
            break
          fi
          ${sleep} 0.1
        done
        if ! [ -S ${relaySocket} ]; then
          echo "通知をホストへ送るsocatのソケット${relaySocket}ができません" >&2
          exit 1
        fi
        ${socat} -t0 UNIX-LISTEN:notify.vsock_8888,fork UNIX-SENDTO:${relaySocket} &
      '';
    in
    # 上流が起動スクリプトへsocatの行を出すのは、vsockのCIDが決まっているVMだけ。
    # 行が無いVMで置き換えようとすると`--replace-fail`でビルドが失敗して、
    # 上流が行を変えた時の失敗と見分けられなくなる。
    # CIDは`microvm.vsock.cid`の他に`cloud-hypervisor.extraArgs`の`--vsock`からも拾われるので、
    # オプションを見ずに、上流のランナが出した判定の結果を読む。
    # `declaredRunner`ではなく差し替える前のランナから読むので、自分の定義とは循環しない。
    lib.mkIf (config.microvm.hypervisor == "cloud-hypervisor" && upstreamRunner.supportsNotifySocket) {
      assertions = [
        {
          # 上流は、ゲストが送信側を閉じたことをホストへ伝えないcloud-hypervisor 52以前のために、
          # 0.2秒のあいだ何も流れない接続を切る`-T0.2`をsocatへ渡している。
          # 接続から0.2秒以内に中身が届かないと読む前に切ってしまうので、ここでは引き継がない。
          # 53以降は送信側を閉じたことが伝わって、socatは通知の終わりで接続を閉じる。
          assertion = lib.versionAtLeast config.microvm.cloud-hypervisor.package.version "53";
          message = ''
            cloud-hypervisorが53より古いので、microVMの起動完了の通知の中継が通知の終わりを知れません。
            `nixos/host/seminar/microvm-notify.nix`を見直してください。
          '';
        }
      ];

      microvm.declaredRunner = upstreamRunner.overrideAttrs (old: {
        buildCommand = old.buildCommand + ''
          microvm_run=$(readlink "$out/bin/microvm-run")
          rm "$out/bin/microvm-run"
          substitute "$microvm_run" "$out/bin/microvm-run" \
            --replace-fail ${lib.escapeShellArg upstreamRelay} ${lib.escapeShellArg relay}
          chmod +x "$out/bin/microvm-run"
        '';
      });
    };
in
{
  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.extraModules = [ notifyRelay ];
      }
    );
  };
}
