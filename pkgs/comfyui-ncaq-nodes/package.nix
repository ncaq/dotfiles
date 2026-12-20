# ComfyUIの自作カスタムノードをまとめたもの。
#
# 出力はそのまま`custom_nodes/`配下の1ディレクトリになる形をしていて、
# `nixos/host/bullet/comfyui/custom-node.nix`が配置する。
# どのノードがあるかは`src/__init__.py`に並んでいる。
#
# Pythonで書いているのは、ComfyUIがノードをPythonのモジュールとして読み込むからである。
# 補助プログラムの言語の基準では、ライブラリが言語を決める場合に当たる。
#
# ビルドにComfyUIのPython環境は使わず、インタプリタだけを借りる。
# CUDA版torchを含む環境は巨大だからである。
# バイトコンパイルとテストだけならインタプリタと少しのライブラリで足りる。
# ComfyUI本体やtorchに触れる部分の誤りは、
# ComfyUIの環境を見る`checks.pyright`が型検査で拾う。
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
  inherit (comfyui) python;
  # ComfyUI本体やtorchに触れないモジュールのpytest。
  # 動画の読み書きのテストのためにPyAVとnumpyを足す。
  #
  # 配るderivationの`checkPhase`では走らせない。
  # テストを入力に含めると、テストを書き換えただけで配るノードのstoreパスが変わり、
  # 適用のたびにComfyUIのコンテナが再起動してモデルを読み直すことになる。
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
  # RewriteEditPromptが使うPE-I2Iは公式のシステムプロンプトと組で学習されているので、
  # そのファイルを公式リポジトリから取ってノードの隣へ置く。
  # Qwen Research Licenseのファイルなので、
  # 本文をこのリポジトリへ取り込んで再配布することはしない。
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

  # 配るものだけを入力にする。
  src = lib.fileset.toSource {
    root = ./.;
    fileset = ./src;
  };

  nativeBuildInputs = [ python ];

  # nixpkgsのPythonパッケージと同じく、バイトコードをビルド時に作って一緒に配る。
  # storeは読み取り専用なので、配らなければComfyUIは起動のたびにコンパイルし直す。
  #
  # 文法エラーがあるとここで落ちる。
  # 以前は構文検査だけのために自前で`compile()`を呼んでいたが、
  # ビルドの成果物として作れば検査は副産物になる。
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

  # flakeが自作パッケージの`tests`を`checks`へ加える。
  passthru.tests.pytest = pytestCheck;

  meta = {
    description = "ComfyUIの自作カスタムノードをまとめたもの";
    license = lib.licenses.gpl3Plus;
  };
}
