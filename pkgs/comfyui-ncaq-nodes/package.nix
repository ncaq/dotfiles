# ComfyUIの自作カスタムノードをまとめたもの。
#
# 出力はそのまま`custom_nodes/`配下の1ディレクトリになる形をしていて、
# `nixos/host/bullet/comfyui/custom-node.nix`が配置する。
# どのノードがあるかは`src/__init__.py`に並んでいる。
#
# Pythonで書いているのは、ComfyUIがノードをPythonのモジュールとして読み込むからである。
#
# 型注釈の無い上流に触れるファイルは、strictのUnknown系をそのファイルの`# pyright:`で落とし、
# 上流に型が付いたら外す。
{
  lib,
  stdenvNoCC,
  runCommand,
  fetchFromGitHub,
  # nixpkgsのComfyUI。
  # 実際にノードを読み込むのはCUDAを有効にした`pkgsCuda`の方だが、
  # 借りるのはインタプリタだけで、インタプリタはCUDAの有無で変わらないので、
  # 全てのシステムにあるこちらから取る。
  comfyui,
}:
let
  # ComfyUIが使うPythonでバイトコンパイルしてテストする。
  # 版を手で書くと、nixpkgsがComfyUIのPythonを変えた時に追従し忘れて、
  # ComfyUIのPythonに無い構文に依存してもテストで気付けなくなる。
  #
  # ComfyUIのPython環境は使わず、インタプリタだけを借りる。
  # torchを含む環境は巨大で、
  # バイトコンパイルとテストだけならインタプリタと少しのライブラリで足りる。
  # ComfyUI本体やtorchに触れる部分の誤りは、
  # ComfyUIの環境を見る`checks.pyright`が型検査で拾う。
  inherit (comfyui) python;
  # ComfyUI本体やtorchに触れないモジュールのpytest。
  # 動画の読み書きのテストのためにPyAVとnumpyを足す。
  pytestCheck =
    runCommand "comfyui-ncaq-nodes-pytest"
      {
        nativeBuildInputs = [
          (python.withPackages (pythonPkgs: [
            pythonPkgs.av
            pythonPkgs.numpy
            pythonPkgs.pytest
          ]))
        ];
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [
            ./pyproject.toml
            ./src
            ./tests
          ];
        };
      }
      ''
        cd $src
        # storeは読み取り専用なので、キャッシュを書かせない。
        PYTHONDONTWRITEBYTECODE=1 pytest -p no:cacheprovider
        touch $out
      '';
  # RewriteEditPromptがPE-I2Iへ渡す公式のシステムプロンプト。
  # Qwen Research Licenseのファイルなので、
  # 本文をこのリポジトリへ取り込んで再配布することはせず、
  # 公式リポジトリから取ってノードの隣へ置く。
  qwenImage21 = fetchFromGitHub {
    owner = "QwenLM";
    repo = "Qwen-Image-2.1";
    rev = "ab96caa944157ca28a4f36b695c3047549f48f98";
    hash = "sha256-Dp5iKHHn27pgv59klJUe2SKyZZ4enPlae4OaAX4X3PY=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "comfyui-ncaq-nodes";
  version = "0.1.0";

  # 配るものだけを入力にして、テストは`passthru.tests`で走らせる。
  # テストを書き換えただけで配るノードのstoreパスが変わると、
  # 適用のたびにComfyUIのコンテナが再起動してモデルを読み直すことになる。
  src = lib.fileset.toSource {
    root = ./.;
    fileset = ./src;
  };

  nativeBuildInputs = [ python ];

  # nixpkgsのPythonパッケージと同じく、バイトコードをビルド時に作って一緒に配る。
  # storeは読み取り専用なので、配らなければComfyUIは起動のたびにコンパイルし直す。
  # 文法エラーもここで落ちるので、構文の検査を別に用意しなくて済む。
  #
  # stdenvが`SOURCE_DATE_EPOCH`を設定しているので、
  # バイトコードはソースの更新日時ではなくハッシュで照合する形式になり、
  # storeへ入って更新日時が変わっても無効にならない。
  buildPhase = ''
    runHook preBuild
    python -m compileall -q src
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    cp -r src $out
    cp ${qwenImage21}/prompt_rewrite/prompts/system_prompt_edit.txt $out/system_prompt_edit.txt

    runHook postInstall
  '';

  passthru.tests.pytest = pytestCheck;

  meta = {
    description = "ComfyUIの自作カスタムノードをまとめたもの";
    license = lib.licenses.gpl3Plus;
  };
}
