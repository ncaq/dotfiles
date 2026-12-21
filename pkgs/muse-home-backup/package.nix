# MuseのVMのホームを、seminarの上の作業環境のynspiseへ流し込むコマンド。
#
# `home/muse/home-backup.nix`が、ホームディレクトリを`override`で渡して入れる。
# なぜynspiseへ流し込むのかと、履歴がどう残るのかは、そちらの冒頭に書いてある。
#
# 定期的に細かく実行するものなので、
# 実行する側が手順を判断しなくて済むように、rsyncの引数をここで固定している。
# 引数は受け付けない。
#
# rsyncを1回呼ぶだけなので、シェルスクリプトにしています。
{
  lib,
  openssh,
  rsync,
  runCommand,
  util-linux,
  writeShellApplication,
  writeShellScriptBin,
  writeText,
  # 流し込むホームディレクトリ。
  # ynspiseにも同じパスで置く(`nixos/host/ynspise/persist.nix`)。
  homeDirectory ? "/home/hatch",
}:
let
  # ynspiseへ入るsshの設定の名前(`home/muse/ynspise.nix`)。
  host = "ynspise";
  # 流し込む先に置かないもの。
  # パスは流し込むホームディレクトリからの相対で、`/`で始めてホームディレクトリの直下に限る。
  # 前に流し込んだものに後から足した時も、`--delete-excluded`で流し込む先から消える。
  # ただしseminarが取ったスナップショットには残る。
  excludes = [
    # 秘密鍵とトークン。
    # VMを作り直した時は、鍵の再発行とトークンの取り直しで対応する。
    "/.gnupg/private-keys-v1.d/"
    "/.ssh/id_*"
    "/.config/gh/hosts.yml"
    "/.claude/.credentials.json"
    # ホームディレクトリの下のNixのストア(`home/muse/nix-daemon.nix`)。
    # ホームの下のシンボリックリンクの多くがここを指すので、
    # 戻した直後はリンク切れになるが、`install.sh`を実行し直せば戻る。
    "/nix/"
    # 消えても作り直されるもの。
    "/.cache/"
    # ゴミ箱へ移す前の状態はseminarが取ったスナップショットに残る。
    "/.local/share/Trash/"
  ];
  excludeFile = writeText "muse-home-backup-excludes" (lib.concatLines excludes);

  mkMuseHomeBackup =
    {
      rsync,
      ssh,
    }:
    writeShellApplication {
      name = "muse-home-backup";
      runtimeInputs = [
        rsync
        util-linux
      ];
      text = ''
        if [[ $# -ne 0 ]]; then
          echo "muse-home-backup: takes no arguments" >&2
          exit 2
        fi

        # 二重に起動しないためのロック。
        # ストアの中の除外の一覧を読み取り専用で開いて、そこにロックを掛ける。
        # 書き込める場所にロックのファイルを作ると、
        # `/tmp`などはVMによって無いことがあり、ホームの下に作ると流し込むものに混ざる。
        # 同じ版のコマンド同士でだけ排他になるが、
        # 版が変わるのは設定を適用した時だけなので足りる。
        exec 9<${excludeFile}
        if ! flock --nonblock 9; then
          echo "muse-home-backup: another run is in progress" >&2
          exit 0
        fi

        status=0
        # 引数の意味:
        #
        # - `--archive`: シンボリックリンクはリンクのまま送る。
        #   ホームの下のリンクの多くは除外した`/nix`を指すので、辿ると送れない
        # - `--hard-links`: Nixのプロファイルの外でもハードリンクを保つ
        # - `--numeric-ids`: 所有者を名前ではなく数値のIDで送る。
        #   VMのファイルはrootの所有でグループがnogroupなので、ynspiseでも同じ数値にする
        # - `--no-devices --no-specials`: gpg-agentのソケットのような特殊ファイルは送れないので送らない
        # - `--one-file-system`: ホームの下にあるtmpfsや読み取り専用のマウントを辿らない。
        #   辿ると権限のエラーで失敗する
        # - `--delete --delete-excluded`: 流し込む先はVMの今の状態の写しにする。
        #   消したものの履歴はseminarが取ったスナップショットに残る
        # - `--rsync-path`: 所有者を保って書き込むために、ynspiseではsudoを通してrootとして受け取る
        # - `--rsh`: MuseのVMではsshがhome-managerの置いた設定を読まないので、`-F`で指定する。
        #   理由は`home/muse/git-ssh.nix`に書いている。
        #   定期的に動かすので、対話的な確認は求めずに失敗させる
        rsync \
          --archive \
          --hard-links \
          --numeric-ids \
          --no-devices \
          --no-specials \
          --one-file-system \
          --delete \
          --delete-excluded \
          --exclude-from=${excludeFile} \
          --rsync-path='sudo rsync' \
          --rsh=${lib.escapeShellArg "${lib.getExe ssh} -F ${homeDirectory}/.ssh/config -o BatchMode=yes"} \
          --stats \
          --human-readable \
          ${lib.escapeShellArg "${homeDirectory}/"} \
          ${lib.escapeShellArg "${host}:${homeDirectory}/"} ||
          status=$?

        # 24は転送中にファイルが消えたことを表す。
        # 動いているVMの中を送るので毎回のように起きる。
        # 残りのファイルは送れているので成功として扱う。
        if [[ $status -eq 24 ]]; then
          echo "muse-home-backup: some files vanished during the transfer; treating as success" >&2
          status=0
        fi
        exit "$status"
      '';
    };

  # 渡された引数を出して、指定した終了コードで終わる代わりの`rsync`で、
  # 引数の組み立てと終了コードの扱いを確かめる。
  # 実際に転送できることは、MuseのVMから実行して確かめるしかない。
  fakeRsync =
    exitCode:
    writeShellScriptBin "rsync" ''
      printf '%s\n' "$@"
      exit ${toString exitCode}
    '';
  commandTest =
    let
      backupWith =
        exitCode:
        mkMuseHomeBackup {
          rsync = fakeRsync exitCode;
          ssh = openssh;
        };
    in
    runCommand "muse-home-backup-command-test" { nativeBuildInputs = [ util-linux ]; } ''
      fail() {
        echo "$1" >&2
        exit 1
      }

      # 流し込む元と先は、同じホームディレクトリのパスになる。
      args=$(${lib.getExe (backupWith 0)}) || fail "succeeded rsync failed"
      tail -n 2 <<< "$args" > endpoints
      printf '%s\n' ${lib.escapeShellArg "${homeDirectory}/"} ${lib.escapeShellArg "${host}:${homeDirectory}/"} > expected
      diff expected endpoints || fail "unexpected source or destination"
      grep --quiet --line-regexp -- "--exclude-from=${excludeFile}" <<< "$args" || fail "exclude file is not passed"

      # 転送中に消えたファイルは成功として扱う。
      ${lib.getExe (backupWith 24)} > /dev/null || fail "exit code 24 is not treated as success"

      # それ以外の失敗はそのまま返す。
      status=0
      ${lib.getExe (backupWith 23)} > /dev/null 2>&1 || status=$?
      [[ $status -eq 23 ]] || fail "exit code 23 became $status"

      # 引数は受け付けない。
      if ${lib.getExe (backupWith 0)} --dry-run > /dev/null 2>&1; then
        fail "an argument was accepted"
      fi

      # 他の実行がロックを持っている間は、rsyncを呼ばずに成功で終わる。
      exec 9<${excludeFile}
      flock 9
      locked=$(${lib.getExe (backupWith 1)} 2> /dev/null) || fail "locked run failed"
      [[ -z $locked ]] || fail "rsync was called while locked"
      exec 9<&-

      touch "$out"
    '';
in
(mkMuseHomeBackup {
  inherit rsync;
  ssh = openssh;
}).overrideAttrs
  (old: {
    passthru = (old.passthru or { }) // {
      tests.command = commandTest;
    };
  })
