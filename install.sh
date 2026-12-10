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
    # この構成ではrootとrootになれるユーザしかNixを使えません。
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

# 他のインストーラで入れたNixではflakesが有効とは限らないので、
# このスクリプトとdotfiles-installが起動するnixで有効にします。
# `extra-`の設定なので元の設定は消さず、
# 既に`NIX_CONFIG`があればその後ろへ足します。
NIX_CONFIG=$(printf '%s\n%s' "${NIX_CONFIG:-}" 'extra-experimental-features = nix-command flakes')
export NIX_CONFIG

# Nixがgitリポジトリのflakeを読むのに`git`コマンドを要らない版か。
# 2.20からはlibgit2で読むので要りません。
# `nix --version`は`nix (Nix) 2.36.0`のように最後の欄が版です。
nix_reads_git_without_command() {
  local version major minor
  version=$(nix --version)
  IFS=. read -r major minor _ <<<"${version##* }"
  ((major > 2 || (major == 2 && minor >= 20)))
}

# gitが入っているか、gitを要らないNixか。
if command -v git >/dev/null 2>&1 || nix_reads_git_without_command; then
  # そのまま実行します。
  exec nix run '.#dotfiles-install' -- "$@"
else
  # Nix-on-Droidの初期環境にはgitが無く、
  # そこのNix 2.18.4はgitリポジトリのflakeを読むのに`git`コマンドを呼びます。
  # 本体をビルドする前の話なので本体の依存関係ではなくここでgitを足します。
  # flakeを読めればよいので最小構成のgitにします。
  # 上流が初期環境のNixを2.20以降に上げたら、この分岐は消せます。
  exec nix shell 'nixpkgs#gitMinimal' --command nix run '.#dotfiles-install' -- "$@"
fi
