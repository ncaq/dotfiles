/**
  pythonRequirements: `requirements.txt`の中身から、nixpkgsのPythonパッケージを選ぶ関数を作る。

  型: { requirements :: String, overrides ? AttrSet } -> (pythonPkgs -> [ derivation ])

  # 引数

  - `lib`: 文字列とリストの操作に使う
  - `requirements`: `requirements.txt`の中身
  - `overrides`: nixpkgsの属性名で引けない依存の対応。
    下の決まりで揃えた名前から、`pythonPkgs`を受け取ってパッケージを返す関数への対応

  # 返り値

  Pythonのパッケージセットを受け取って、依存のパッケージのリストを返す関数。
  `python.withPackages`やnixpkgsの`services.comfyui.extraPackages`へそのまま渡せる。

  # なぜ必要か

  ソースを配置するだけで動くPythonの拡張は、依存を`requirements.txt`でしか宣言していない。
  手書きのリストに写すと、版を上げた時に依存の増減へ追随し忘れて、
  実行時のImportErrorになるまで気付けない。
  ここで導けば、nixpkgsに無い依存が増えた時に評価エラーで気付ける。

  # 名前の決まり

  PyPIの名前を小文字にして、`_`と`.`を`-`へ置き換えたものを、nixpkgsの属性名とみなす。
  バージョンの制約は無視して、nixpkgsの版をそのまま使う。

  `git+https://github.com/facebookresearch/sam2`のようにURLだけを書いた行は、
  末尾のパスの要素を名前とみなす。

  コメントの行と空行と、`-r`のようなオプションの行は読み飛ばす。

  `requirements.txt`の中の並び替えだけで環境が作り直されないように、
  名前の順に並べて重複を除く。
*/
{ lib }:
let
  normalize = name: lib.toLower (builtins.replaceStrings [ "_" "." ] [ "-" "-" ] name);
  scheme = "[[:space:]]*[A-Za-z][A-Za-z0-9+.-]*://";
  identifier = "[A-Za-z0-9][A-Za-z0-9._-]*";
  # 1行から依存の名前を取り出す。依存を書いていない行は`null`になる。
  requirementName =
    line:
    let
      url = builtins.match "${scheme}[^[:space:]]*/(${identifier})[[:space:]]*" line;
      plain = builtins.match "[[:space:]]*(${identifier}).*" line;
    in
    if builtins.match "${scheme}.*" line != null then
      if url != null then lib.head url else throw "pythonRequirements: URLの行から依存の名前を取り出せません: ${line}"
    else if plain != null then
      lib.head plain
    else
      null;
  requirementNames =
    requirements:
    lib.pipe requirements [
      (lib.splitString "\n")
      (map requirementName)
      (lib.filter (name: name != null))
      (map normalize)
      (lib.sort lib.lessThan)
      lib.unique
    ];
  pythonRequirements =
    {
      requirements,
      overrides ? { },
    }:
    pythonPkgs:
    map (name: (overrides.${name} or (pkgs: pkgs.${name})) pythonPkgs) (requirementNames requirements);

  # 以下は末尾の`assert`のための入力。
  names = requirementNames ''
    # コメントだけの行
    Pillow
    ultralytics>=8.3.162
      typing_extensions  # 行末のコメント
    ruamel.yaml[jinja2]==0.18

    -r other.txt
    git+https://github.com/facebookresearch/sam2
    pillow
  '';
  expectedNames = [
    "pillow"
    "ruamel-yaml"
    "sam2"
    "typing-extensions"
    "ultralytics"
  ];
  resolved =
    pythonRequirements
      {
        requirements = ''
          numpy
          segment-anything
        '';
        overrides.segment-anything = pkgs: "${pkgs.numpy}を使って組んだもの";
      }
      {
        numpy = "numpy";
      };
  expectedResolved = [
    "numpy"
    "numpyを使って組んだもの"
  ];
in
assert lib.assertMsg (
  names == expectedNames
) "requirements.txtから取り出した名前が違います: ${builtins.toJSON names}";
assert lib.assertMsg (
  resolved == expectedResolved
) "パッケージセットと`overrides`から選んだものが違います: ${builtins.toJSON resolved}";
pythonRequirements
