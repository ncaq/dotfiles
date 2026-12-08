# cdn.ncaq.netのステージングから配信ディレクトリへ、配信してよいものだけを写すコマンド。
#
# 同じディレクトリの`module.nix`が定義する`cdn-ncaq-net-sync.service`から呼ばれる。
#
# ```console
# cdn-ncaq-net-sync <ステージングのpublic> <書き終えた印のファイル> <配信ディレクトリ>
# ```
#
# `public`がシンボリックリンクだったら写さずに失敗させます。
# 同期は隔離された場所で動くので、
# リンクの先にあるのはホストのファイルではなく空のディレクトリだったりします。
# そのまま写すと`--delete`で配信ディレクトリが空になるので、写す前に止めます。
#
# 同期の途中で次のジョブが印を更新しても、
# path unitからの起動は今動いている起動にまとめられて、もう一度は走りません。
# 写し始める前の印の時刻を覚えておいて、
# 写し終えた時に更新されていたら写し直します。
#
# `--archive`はリンクや所有者を持ち込むので使わず、必要なものだけを指定します。
# 比べるのは既定のサイズとmtimeで、中身は読みません。
# checkoutのたびにmtimeは変わりますが、
# cdn.ncaq.netのワークフローは`--checksum`付きで`--times`無しのrsyncでステージングへ書くので、
# 中身が変わらないファイルはステージングでmtimeが保たれます。
#
# rsyncを呼んで時刻を比べるだけなので、シェルスクリプトにしています。
{
  coreutils,
  rsync,
  runCommand,
  localLib,
  testers,
  writeShellApplication,
}:
let
  sync = writeShellApplication {
    name = "cdn-ncaq-net-sync";
    runtimeInputs = [
      coreutils
      rsync
    ];
    text = ''
      deploy_public=$1
      deploy_stamp=$2
      cdn_root=$3
      seen=$(mktemp)
      while true; do
        touch --reference="$deploy_stamp" "$seen"
        if [[ -L $deploy_public || ! -d $deploy_public ]]; then
          echo "$deploy_public is not a real directory" >&2
          exit 1
        fi
        rsync \
          --recursive \
          --times \
          --perms \
          --chmod=D755,F644 \
          --delete \
          --delete-after \
          --delay-updates \
          --no-links \
          --no-devices \
          --no-specials \
          -- "$deploy_public/" "$cdn_root/"
        if [[ ! $deploy_stamp -nt $seen ]]; then
          break
        fi
        echo "$deploy_stamp was updated during sync, syncing again"
      done
    '';
  };

  # 何を写して何を捨てるかは、コマンドだけで決まるので、ユニットを動かさずに確かめます。
  # 同期のオプションが外れても、ビルドは通り、普通のファイルは今まで通り写ります。
  #
  # トピックごとに別のderivationにして、それぞれが空のステージングから始めます。
  # 引数の`script`には、ステージングへ置くものと、同期の後に確かめることを書きます。
  mkCommandTest =
    topic: script:
    runCommand "cdn-ncaq-net-sync-command-test-${topic}" { nativeBuildInputs = [ sync ]; } ''
      fail() {
        echo "$1" >&2
        exit 1
      }
      expect() {
        if [ "$1" != "$2" ]; then
          echo "expected: $1" >&2
          echo "actual: $2" >&2
          exit 1
        fi
      }
      # ジョブがするように、書き終えた印を更新してから同期します。
      run_sync() {
        touch staging/deployed
        cdn-ncaq-net-sync "$PWD/staging/public" "$PWD/staging/deployed" "$PWD/cdn"
      }
      # 配信ディレクトリにあるものを、リンクも含めて全て並べます。
      served() {
        (cd cdn && find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort)
      }

      # `outside`はステージングの外にある、配信してはいけないものです。
      mkdir -p outside staging/public cdn
      echo secret > outside/secret

      ${script}
      touch "$out"
    '';

  commandTests = {
    # ジョブが置いたリンクがそのまま写ると、配信する側がリンクを辿ってホストのファイルを配信します。
    command-links = mkCommandTest "links" ''
      mkdir staging/public/sub
      echo hello > staging/public/a.txt
      echo nested > staging/public/sub/b.txt
      ln -s "$PWD/outside/secret" staging/public/file-link
      ln -s "$PWD/outside" staging/public/sub/dir-link

      run_sync
      expect "a.txt
      sub
      sub/b.txt" "$(served)"
      expect "nested" "$(cat cdn/sub/b.txt)"
    '';

    # 配信する側はother権限で読むので、ジョブが付けた権限は持ち込まずに揃えます。
    command-permissions = mkCommandTest "permissions" ''
      mkdir staging/public/sub
      echo hello > staging/public/a.txt
      chmod 600 staging/public/a.txt
      chmod 700 staging/public/sub

      run_sync
      expect "644" "$(stat --format=%a cdn/a.txt)"
      expect "755" "$(stat --format=%a cdn/sub)"
    '';

    # ステージングから消えたファイルが配信ディレクトリに残ると、消したはずのものを配信し続けます。
    command-delete = mkCommandTest "delete" ''
      echo hello > staging/public/a.txt
      echo stale > staging/public/stale.txt
      run_sync
      expect "a.txt
      stale.txt" "$(served)"

      rm staging/public/stale.txt
      run_sync
      expect "a.txt" "$(served)"
    '';

    # `public`自体がリンクだと、`--no-links`の効かない転送元のパスでリンクが辿られます。
    # 写す前に止まるので、`--delete`で配信中の中身が消えることもありません。
    command-linked-public = mkCommandTest "linked-public" ''
      echo hello > staging/public/a.txt
      run_sync

      mv staging/public staging/public.orig
      ln -s "$PWD/outside" staging/public
      if message=$(run_sync 2>&1); then
        fail "public is a link but sync succeeded: $message"
      fi
      expect "$PWD/staging/public is not a real directory" "$message"
      expect "a.txt" "$(served)"
    '';
  };
in
sync.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    tests = commandTests // {
      # ディレクトリの所有者とユニットの隔離は、実際のユニットを動かさないと確かめられない。
      nixos = import ./nixos-test.nix { inherit localLib testers; };
    };
  };
})
