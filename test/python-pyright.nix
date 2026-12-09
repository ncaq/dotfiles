/**
  pythonPyright: リポジトリ内のPythonをpyrightで型検査するためのderivation群。

  型: { pkgs, comfyui } -> { typecheckDir, typecheckDirFull, check, checkFull }

  引数:
    pkgs - pyrightとlinkFarmを取るためのnixpkgs
    comfyui - nixpkgsのComfyUIのパッケージ。
              `pythonEnv`と`src`を持ち、`extraPackages`を`override`できるもの。
              実際に動かしているホストと同じ変種を渡すこと。
              違う変種を渡すと誰も実行しない環境のクロージャを別に持つことになる。
              使うのは`typecheckDirFull`と`checkFull`だけなので、
              comfyuiをビルドできないシステムでも`typecheckDir`と`check`は使える。

  戻り値:
    typecheckDir - pyrightがimport解決に使うもののうち、ComfyUIの環境に頼らないものを並べたディレクトリ
    typecheckDirFull - `typecheckDir`に、ComfyUIのPython環境とソースを足したディレクトリ
    check - `typecheckDir`だけで、ComfyUIの環境に頼らないPythonを型検査するderivation
    checkFull - `typecheckDirFull`で、リポジトリ内の全てのPythonを型検査するderivation。
                どちらも`pyrightconfig.json`をそのまま使ってpyrightを走らせる

  検査する対象:
    リポジトリ内の全てのPythonファイル。
    `pyrightconfig.json`の`include`は`.`で、
    検査しないものを`exclude`で挙げる形にしている。

    検査する場所を`include`へ並べる形だと、
    新しくPythonを置いた時に足し忘れると黙って未検査になる。
    実際に`pkgs`の下のPythonのパッケージが長らく検査対象外だったことがある。
    pyrightは`include`の外を認識しないのでこの漏れを報告できないため、
    そもそも漏れようがない形にする。

  なぜ`exclude`に既定値を書き直すか:
    pyrightの`exclude`の既定値は、
    `node_modules`と`__pycache__`と、
    ドットで始まる名前を落とす3つのglobになっている。
    `exclude`を書くとこの既定値ごと上書きされるので、
    落としたいものを1つ足すだけでも全部書き直す必要がある。
    ドットで始まる名前が落ちなくなると`.direnv`の中まで走査してしまい、
    検査が終わらなくなる。

    `result*`は`nix build`のout-linkで、
    Nix storeのシステムクロージャを指している。
    pyrightは`.gitignore`を見ないので、
    ここを明示しないとstore内のPythonを数千ファイル検査してしまう。

  なぜ必要か:
    型アノテーションが書かれているのに型検査が無かった。
    カスタムノードの誤りはComfyUIがノードを読み込む時まで表面化せず、
    treefmtのruffはlintだけで型は見ない。

  import解決に何が要るか:
    `comfy`や`nodes`や`folder_paths`はPyPIには無く、
    ComfyUI本体のソースツリーの直下に置かれた素のモジュールなので、
    `src`を`extraPaths`へ入れて解決させる。
    nixpkgsがパッケージに当てるパッチは既定のディレクトリを変えるだけで、型には関わらない。
    `torch`や`av`などのサードパーティは`pythonEnv`が持っている。
    Nixのpython envは`bin/python`と`lib/pythonX.Y/site-packages`を備えていて、
    pyrightの`venvPath`と`venv`がそのまま使える形をしているため、
    venvを別に作る必要はない。

    NixOS Testのテストスクリプト(`lib/nixos-test-script.nix`)は、
    マシンの型をNixOSのtest driverの`test_driver`から読み込む。
    test driverのパッケージはQEMUなどの実行時の依存を連れてくるので環境へは足さず、
    ソースだけを`extraPaths`へ入れて解決させる。
    ソースは型注釈が揃っていて、上流がビルドの時に型検査している。
    test driver自身が読み込むサードパーティは解決できないが、
    テストスクリプトが触るマシンの操作の型には関わらない。

  なぜComfyUIの環境を含むものと含まないものに分けるか:
    ComfyUIのPython環境はCUDA版torchを含んで巨大なので、
    実際にComfyUIを動かしているホストでしか取得したくない。
    一方でNixOS Testのテストスクリプトは、test driverのソースがあれば型検査できる。
    `typecheckDir`はその分だけを並べたもので、どのホストでもすぐに用意できる。
    ComfyUIのカスタムノードのimportは解決できない。
    カスタムノードまで型検査するホストは`typecheckDirFull`を使う。

    `check`は、ComfyUIのカスタムノードより外のPythonが、
    `typecheckDir`だけで型検査を通ることを確かめる。
    外のPythonがComfyUIの環境にしか無いモジュールを読み込むと、
    `checkFull`は通るのに、ComfyUIを動かしていないホストのエディタでは通らなくなる。
    落ちた時は、読み込んだものを`typecheckDir`へ足すか、
    そのPythonの置き場所を`comfyuiDependent`へ足すかを決める。

  なぜテスト用の`pytest`も同じ環境へ足すか:
    テストは`pytest`を使うが、ComfyUIの環境が持っているとは限らない。
    `extraPackages`で足せば環境を分けずに済む。
    環境が1つなら`venvPath`と`venv`が1組で済み、
    Pythonのバージョン文字列をコミットするファイルへ書かずに済む。

  なぜuvやuv2nixで依存を用意しないか:
    uv2nixは`uv.lock`のPyPI依存をNixへ持ち込むためのものだが、
    ComfyUI側はそもそも`comfy`や`nodes`がPyPIに無く、
    torchのスタブはtorch本体に同梱されているため、
    PyPIからは揃わない。
    どちらも実際に動く環境と型検査の見る環境がずれる方が困る。

  なぜ`strict`にして例外をファイル側へ置くか:
    `standard`は`dict`の型引数の書き忘れも、
    値の型が不明なまま流れていることも報告しない。
    型を書いているつもりで効いていない場所が生まれるので`strict`を採る。

    ただし`strict`の`reportUnknown*`系は、
    型注釈を持たないComfyUI本体や、
    注釈の埋まっていないスタブしか持たない外部ライブラリに触れる式を全て挙げてしまう。
    これは自分のコードを直しても消えない。

    設定側でこの3ルールを落とすと、
    自分のコードの型が失われている箇所まで一緒に見逃す。
    実際、JSONを`isinstance`だけで受けていた`translate-text`は、
    `strict`にして初めて要素の型が不明なまま流れていると分かった。

    そのため設定は`strict`のままにして、
    外部の型が無いことが原因だと1件ずつ確認できたファイルにだけ、
    ファイル先頭の`# pyright:`コメントで理由付きで落とす。
    どのファイルで落としているかは、
    増減のたびにここを直すことになるので書かない。
    `# pyright:`をgrepすれば分かる。

  なぜ`strict`にも入っていないルールを足すか:
    pyrightには`strict`でも既定でオフのルールがある。
    そのうち現状のコードで指摘が出ないものを有効にしておく。
    今は無料で、後から書くコードだけが引っ掛かる。

    特に`reportUnnecessaryTypeIgnoreComment`は、
    要らなくなった`# pyright: ignore`を報告する。
    抑制はどれも上流の型の不足が理由なので、
    上流に型が付いた時に外し忘れずに済む。

  なぜコミットされた`pyrightconfig.json`を作業ディレクトリへ複製して使うか:
    設定をここで生成すると、
    エディタやコーディングエージェントが読む設定とCIの設定が別物になり、
    片方だけ通る状態を作ってしまう。
    リポジトリと同じ相対パスの並びを再現して同じ設定を読ませれば、
    このcheckが通ることがそのままエディタでも通ることを意味する。
*/
{ pkgs, comfyui }:
let
  inherit (pkgs) lib;

  # 検査対象はリポジトリ内の全Pythonファイル。
  # `pyrightconfig.json`の`include`が`.`なので、
  # ここも同じく全部を渡さないとエディタとCIで見る範囲がずれる。
  #
  # `.pyi`はスタブを自作した場合にimport解決へ影響するので、
  # `include`を`.`にして漏れようがなくしたのと同じ理由で最初から拾っておく。
  # `typings/`ディレクトリや`py.typed`のような、
  # ここに挙がっていない種類のファイルを置く時はこのfilesetにも足すこと。
  pythonFiles = lib.fileset.fileFilter (file: file.hasExt "py" || file.hasExt "pyi") ../.;

  # ComfyUIのPython環境が無いと型検査できないPythonの置き場所。
  # ここより外のPythonは、`typecheckDir`だけで型検査できる。
  comfyuiDependent = ../pkgs/comfyui-ncaq-nodes;

  # Pythonと設定ファイルだけに絞ることで、
  # 無関係なファイルの変更でcheckが作り直されないようにする。
  mkSource =
    fileset:
    lib.fileset.toSource {
      root = ../.;
      fileset = lib.fileset.unions [
        ../pyrightconfig.json
        fileset
      ];
    };

  # ComfyUIの環境に頼らずに用意できるもの。
  commonEntries = {
    test-driver = pkgs.nixos-test-driver.src;
  };

  # pyrightがリポジトリルートの`.typecheck`から相対パスで辿るものをまとめる。
  # `venvPath`が`.typecheck`で`venv`が`env`、
  # `extraPaths`が`.typecheck/src`と`.typecheck/test-driver`に対応する。
  #
  # `env`には、テストスクリプトを動かすtest driverと同じ、何も足していないPythonを置く。
  # `env`が無いと、pyrightが起動のたびにvenvが見つからないと報告する。
  # `src`は置かない。pyrightは存在しない`extraPaths`を黙って飛ばす。
  typecheckDir = pkgs.linkFarm "typecheck" (commonEntries // { env = pkgs.python3; });

  # ComfyUIのPython環境とソースを足した版。
  typecheckDirFull = pkgs.linkFarm "typecheck-full" (
    commonEntries
    // {
      # 渡されたパッケージが既に持っている`extraPackages`は残して、`pytest`だけを足す。
      env =
        (comfyui.override (old: {
          extraPackages = pythonPkgs: (old.extraPackages or (_: [ ])) pythonPkgs ++ [ pythonPkgs.pytest ];
        })).pythonEnv;
      inherit (comfyui) src;
    }
  );

  mkCheck =
    name: source: typecheck:
    pkgs.runCommand name
      {
        nativeBuildInputs = [ pkgs.pyright ];
      }
      ''
        # pyrightはキャッシュを$HOMEへ書こうとするので、ビルド用の一時領域へ向ける。
        export HOME="$TMPDIR"

        # リポジトリと同じ相対パスの並びを再現する。
        # `pyrightconfig.json`の`include`と`executionEnvironments`が相対パスで書かれていて、
        # そのまま解決できる必要がある。
        cp -r ${source} work
        chmod -R u+w work
        ln -s ${typecheck} work/.typecheck

        cd work
        # ファイル引数を渡すと`pyrightconfig.json`のincludeが上書きされるので引数なしで起動する。
        # `--warnings`で警告も失敗として扱い、import解決が中途半端な状態を通さない。
        pyright --warnings

        touch $out
      '';
in
{
  inherit typecheckDir typecheckDirFull;

  check = mkCheck "pyright" (mkSource (
    lib.fileset.difference pythonFiles comfyuiDependent
  )) typecheckDir;

  checkFull = mkCheck "pyright-full" (mkSource pythonFiles) typecheckDirFull;
}
