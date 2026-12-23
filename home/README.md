# home

home-managerの設定です。
`default.nix`がエントリポイントです。
`mk-linux-home-manager.nix`は、
`flake.nix`がNixOSを介さないhome-managerの構成を組み立てるための関数です。
構成ごとに渡す引数は`flake.nix`の`homeInfo`に書いています。

- `client/`: 人が直接操作するGUIのあるネイティブLinux環境の設定。サーバには適用しない
- `core/`: 全環境で共通の設定
- `hardware/`: NixOSの`hardware`層を読み込んだ実機のホスト専用の設定。GPUを使うものなど
- `linked/`: シンボリックリンクで配置する設定ファイル
- `muse/`: MuseのVM専用の設定。`flake.nix`の`homeInfo`がMuseの構成にだけ渡す
- `wsl/`: WSL2環境専用の設定

## 言語のパッケージマネージャ

言語のパッケージマネージャは、
公開から一定の日数が経ったバージョンだけを取り込むように設定します。
悪意のあるパッケージが公開されてから、
見つかって取り下げられるまでの猶予を取るためです。
設定の名前と単位はパッケージマネージャごとに違うので、
日数と一緒に`core/javascript.nix`などの言語ごとのモジュールにそれぞれ書いています。
