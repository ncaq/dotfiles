{
  # `fusermount3`のラッパと`mount.fuse3`と`/etc/fuse.conf`を用意する。
  # 既定では有効にならず、
  # gvfsや`xdg.portal`のようにFUSEを使うモジュールが自分で有効にする。
  # gocryptfsのように、モジュールを介さずにFUSEでマウントするものを全ホストで使うので、
  # 他のモジュールに頼らずに明示して有効にする。
  programs.fuse.enable = true;
}
