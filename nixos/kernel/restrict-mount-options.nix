/**
  実行ファイルやsetuidやデバイスファイルを置く用途の無いマウントに付けるオプションを、
  `restrictMountOptions`として他のモジュールへ渡す。

  置かれたものが効かないようにする多層防御。
  各ホストの`disk.nix`などで共用して、
  付けるオプションと付けない場所の判断を1か所にまとめる。

  `/`には付けない。
  使い方を絞れずに、何が壊れるかを確かめきれないため。
  `/`のスナップショットを置く`/.snapshots`には付けて、
  スナップショットの中の古い世代のsetuidの実行ファイルを、そこから実行できないようにする。

  `/nix/store`はnixpkgsの`boot.nixStoreMountOpts`が、
  起動時に`ro,nosuid,nodev`のbind mountを重ねているので付けない。
  ストアは実行ファイルの置き場所なので`noexec`は付けられない。
*/
{
  _module.args.restrictMountOptions = [
    "nosuid"
    "nodev"
    "noexec"
  ];
}
