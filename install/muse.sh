# shellcheck shell=bash
# MuseのVMでNixを使えるようにする関数です。
# `install.sh`が読み込んで使います。
#
# ストアの実体は永続するホームディレクトリ配下の`~/nix`に置いて、
# `/nix`をそこへのシンボリックリンクにします。
# 永続するのはホームディレクトリだけで、
# ストアの場所そのものを変えるとbinary cacheが使えなくなるからです。
# 経緯は https://github.com/ncaq/dotfiles/issues/2030 に書いています。

# MuseのVMか。
# Nixを用意する前に判定するので、
# `pkgs/dotfiles-install`の`Probe`の`isMuse`と同じ材料をここでも見ます。
# 材料を選んだ理由はそちらに書いています。
is_muse() {
  [[ -d /opt/muse && -d /opt/hatch ]]
}

# MuseのVMのNixの設定です。
# 適用した後は`home/muse/nix.nix`がホームディレクトリの`nix.conf`に同じものを書きますが、
# 最初の適用までの間はここで渡します。
# 値の理由は`home/muse/nix.nix`に書いています。
muse_nix_config='extra-experimental-features = nix-command flakes
allow-symlinked-store = true
build-users-group =
require-drop-supplementary-groups = false
extra-ignored-acls = user.hatch_tainted user.hatch_tainted.n user.hatch_tainted.u'

# パッチを当てたNixを、ホームディレクトリ配下のストアへ入れます。
#
# 永続するホームディレクトリ配下のファイルには、
# ランタイムが拡張属性を非同期に付けるので、
# パッチを当てていない公式のNixではストアへパスを足せません。
# 公式のインストーラもプロファイルを作る時にパスを足すので失敗し得ます。
# 拡張属性が付かないのはtmpfsだけなので、
# 公式のNixのtarballをtmpfsの`/var/tmp`に展開し、
# bubblewrapでそれを`/nix`に見せて`muse-bootstrap-inside.sh`を動かします。
bootstrap_muse_nix() {
  local store_parent=$1 bootstrap_nix=$2
  # 取ってくるのはパッチを当てたNixだけで、flakeを評価できれば版は問いません。
  # tarballのURLは版を含むので固定しています。
  # このflakeを評価できなくなったら上げます。
  local version=2.36.1
  # 作業ディレクトリは失敗した時に消さずに残して、
  # 再実行した時に取ってきたものや書いたものを使って続きから進めます。
  # 続きから使えるように、乱数ではなく版で決まる名前にします。
  local work=/var/tmp/dotfiles-nix-bootstrap-${version}
  local extract=$work/tarball
  local tarball_dir=$extract/nix-${version}-x86_64-linux
  # 展開したストアを`nix/store`へ移し終えたことを、展開を終えた印にします。
  # 途中で切れていたら、展開しかけたものを消してやり直します。
  if [[ ! -d $work/nix/store ]]; then
    if [[ -e $extract ]]; then
      chmod -R u+w "$extract"
      rm -rf "$extract"
    fi
    mkdir -p "$extract" "$work/nix"
    curl --fail --silent --show-error --location --proto '=https' \
      "https://releases.nixos.org/nix/nix-${version}/nix-${version}-x86_64-linux.tar.xz" |
      tar -xJ -C "$extract" || return
    mv "$tarball_dir/store" "$work/nix/store"
  fi
  # bubblewrapの中のルートは空のtmpfsにして、要るものだけを見せます。
  # ホストのルートをそのまま見せると、
  # `/nix`へマウントするためにホストのルートへディレクトリを作ってしまいます。
  # 永続するストアはホームディレクトリ配下にあるので`/home`を見せます。
  # このリポジトリも見せます。
  # 名前解決とCAのバンドルとプロキシの設定のために`/etc`と`/run`を見せます。
  bwrap \
    --ro-bind /usr /usr \
    --symlink usr/bin /bin \
    --symlink usr/sbin /sbin \
    --symlink usr/lib /lib \
    --symlink usr/lib64 /lib64 \
    --ro-bind /etc /etc \
    --ro-bind /run /run \
    --bind /home /home \
    --ro-bind "$PWD" "$PWD" \
    --bind "$work" "$work" \
    --bind "$work/nix" /nix \
    --proc /proc \
    --dev /dev \
    --tmpfs /tmp \
    --chdir "$PWD" \
    -- bash install/muse-bootstrap-inside.sh "$tarball_dir" "$store_parent" "$bootstrap_nix" ||
    {
      echo "Nixのブートストラップに失敗しました。$work を残したので、install.sh を再実行すると続きから進めます" >&2
      return 1
    }
  # 展開したストアは書き込みを禁止したディレクトリを含むので、消す前に許可します。
  chmod -R u+w "$work"
  rm -rf "$work"
}

# MuseのVMでNixを使えるようにします。
#
# ルートのoverlayへの変更はVMの置き換えで消えるので、
# `/nix`のシンボリックリンクは毎回確かめて張り直します。
setup_muse_nix() {
  local nix_root=$HOME/nix
  # パッチを当てたNixのGCのルートです。
  # 中身は`/nix/store`を指すので、`/nix`を張るまでは辿れません。
  local bootstrap_nix=$nix_root/var/nix/gcroots/dotfiles-bootstrap-nix
  if [[ ! -d $nix_root ]]; then
    mkdir "$nix_root"
    # ホームディレクトリはsetgidでグループがnogroupになっていて、
    # 配下に作られる読み取り専用のディレクトリを、
    # Nixがストアへ足す時のように別の親へrenameできません。
    # ストアの根をグループrootかつsetgidにしておくと、
    # 配下もグループrootになってrenameが通ります。
    chgrp root "$nix_root"
    chmod g+s "$nix_root"
  fi
  if [[ -e /nix && ! -L /nix ]]; then
    echo "/nix がシンボリックリンクではありません。MuseのVMでは $nix_root へのシンボリックリンクにします" >&2
    return 1
  fi
  # 呼び出した人が渡した設定があれば、それも残します。
  export NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG$'\n'}$muse_nix_config"
  if [[ ! -L $bootstrap_nix ]]; then
    bootstrap_muse_nix "$HOME" "$bootstrap_nix" || return
  fi
  ln -sfn "$nix_root" /nix
  # rootのNixはプロファイルを`/nix/var/nix/profiles/per-user/root`に置きます。
  # `home-manager`はプロファイルのディレクトリが無いと止まるので、先に作ります。
  mkdir -p /nix/var/nix/profiles/per-user/root
  # 適用した後はプロファイルのパッチを当てたNixを、
  # それまではGCのルートに置いたものを使います。
  export PATH=$HOME/.nix-profile/bin:/nix/var/nix/gcroots/dotfiles-bootstrap-nix/bin:$PATH
}
