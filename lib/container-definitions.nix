/**
  実機の構成から、`containers.<name>.config`の定義をモジュールのリストとして取り出す関数。

  型: NixosSystem -> String -> [Module]

  取り出したものを別のマシンの`imports`に渡すと、
  実機のコンテナの中と同じ構成を、コンテナの外枠やホスト無しで組み立てられる。
  NixOS Testのマシンはsystemd-nspawnのコンテナなので、
  ホストをブートせずに実機のコンテナの中身を動かして確かめるのに使う。

  `containers.<name>.config`の値は評価が済んだ後の構成で、別のマシンへは読み込ませられない。
  定義を1つずつ書き写すと、モジュールを足した時に写し忘れても気付けない。
*/
nixosSystem: name:
nixosSystem.options.containers.valueMeta.attrs.${name}.configuration.options.config.definitions
