#!/usr/bin/env bash
set -euo pipefail

# 必要なツールチェーンがない場合はこの外側のシェルスクリプトで入れてから、
# `pkgs/dotfiles-install`を起動します。

# どこから呼ばれてもこのリポジトリのflakeを見ます。
cd "$(dirname "$0")"

# NixOS公式のRust製インストーラで最新のNixを入れます。
# 改竄の検証はHTTPSに任せます。
# インストーラが置いているハッシュは同じサーバから来るので、
# 照合しても改竄は防げないためです。
# 取得したスクリプトは最後の行で初めて処理を始めるので、
# 取得が途中で切れても途中までが実行されることはありません。
install_nix() {
  local planner_args=()
  # systemdで起動している環境か。
  # `sd_booted(3)`と同じく`/run/systemd/system`があるかで判断します。
  if [[ ! -d /run/systemd/system ]]; then
    # systemdが無いとインストーラは既定の計画を立てられずに止まるので、
    # デーモンを使わない構成にします。
    # この構成ではrootしかNixを使えないので、
    # sudoできる一般ユーザで実行しても、Nixを入れた後の適用で失敗します。
    planner_args=(linux --init none)
  fi
  # READMEの推奨の形に加えて、リダイレクト先も含めてHTTPS以外の通信を禁止します。
  curl --fail --silent --show-error --location --proto '=https' \
    https://channels.nixos.org/nix-latest/nix-installer |
    # このスクリプトもdotfiles-installもflakeを使うので、flakesを有効にして入れます。
    # dotfilesの設定は`/etc/nix/nix.conf`を管理しないので衝突しません。
    #
    # CIがniks3-publicへ載せているdotfiles-installとその依存関係を最初から取れるようにします。
    # flakeの`nixConfig`にも同じものがありますが、
    # 受け入れる設定をしないと無視されて、
    # 受け入れてもデーモンはroot以外のユーザが指定したキャッシュを使わないので、
    # インストーラに`/etc/nix/nix.custom.conf`へ書いてもらいます。
    # 鍵などの値と`fallback`の理由は`flake.nix`の`nixConfig`と同じです。
    sh -s -- install "${planner_args[@]}" --no-confirm --enable-flakes \
      --extra-conf 'extra-substituters = https://niks3-public.ncaq.net/' \
      --extra-conf 'fallback = true' \
      --extra-conf 'extra-trusted-public-keys = niks3-public.ncaq.net-1:e/B9GomqDchMBmx3IW/TMQDF8sjUCQzEofKhpehXl04=' # editorconfig-checker-disable-line
}

# MuseのVMでは公式のインストーラを使わずにNixを用意するので、
# Nixの用意から先をMuseに必ず入っているNode.jsで書いた`pkgs/dotfiles-install-muse`に任せます。
# 理由と手順はそちらに書いています。
# 判定の材料は`pkgs/dotfiles-install`の`Probe`の`isMuse`と同じで、
# 材料を選んだ理由はそちらに書いています。
if [[ -d /opt/muse && -d /opt/hatch ]]; then
  exec node pkgs/dotfiles-install-muse/src/muse.ts "$@"
fi

# Nixが使えるか。
if ! command -v nix >/dev/null 2>&1; then
  # Nixのインストーラが各シェルの設定から読み込ませるスクリプトです。
  # インストールした直後のこのシェルや、
  # 設定を読まない非対話のシェルではまだ読み込まれていないので、
  # ここで読み込んで`nix`をPATHへ足します。
  # 他のインストーラで入れたNixも、負担にならない範囲で使います。
  nix_profile_scripts=(
    # Rust製のインストーラと、従来のインストーラのマルチユーザのものです。
    /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
    # 従来のインストーラのシングルユーザのものです。
    "${HOME:-}/.nix-profile/etc/profile.d/nix.sh"
  )
  nix_profile_script=
  for candidate in "${nix_profile_scripts[@]}"; do
    if [[ -e $candidate ]]; then
      nix_profile_script=$candidate
      break
    fi
  done
  if [[ -z $nix_profile_script ]]; then
    # どれも無いならNixが入っていないのでインストールします。
    install_nix
    nix_profile_script=${nix_profile_scripts[0]}
  fi
  # shellcheck source=/dev/null
  . "$nix_profile_script"
fi

# このリポジトリのflakeの`nixConfig`を確認せずに受け入れます。
# 書いてあるキャッシュは信用してよいものだけなので、確認は要りません。
# 受け入れないと、端末がある時は受け入れるかを尋ねて、
# devcontainerの`postCreateCommand`のように答える人のいない端末では止まったままになります。
# 適用のコマンドにも`pkgs/dotfiles-install`が同じ設定を渡します。
nix_run=(nix run --accept-flake-config '.#dotfiles-install' --)

# gitが入っているか。
if command -v git >/dev/null 2>&1; then
  # gitが入っている場合はそのまま実行します。
  exec "${nix_run[@]}" "$@"
else
  # Nixを入れたばかりの環境やNix-on-Droidの初期環境にはgitがありません。
  # Nix-on-Droidの初期環境のNix 2.18.4のように、
  # gitリポジトリのflakeを読むのに`git`コマンドを呼ぶNixがあります。
  # どのNixが呼ぶかを見分けるより、gitを足す方が簡単でオーバーヘッドも小さいです。
  # 本体をビルドする前の話なので本体の依存関係ではなくここでgitを足します。
  # flakeを読めればよいので最小構成のgitにします。
  exec nix shell 'nixpkgs#gitMinimal' --command "${nix_run[@]}" "$@"
fi
