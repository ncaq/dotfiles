# PFNの翻訳特化モデルPLaMo Translateをローカルで動かすCLI。
#
# nixpkgsにはまだ無いので自前でパッケージ化している。
# Linuxでは推論をllama.cppの`llama-server`へ任せ、
# モデルをHugging Faceのリポジトリ名で指定した場合は、
# 初回の実行時にHugging Faceのキャッシュへ取得する。
{
  lib,
  python3Packages,
  fetchFromGitHub,
  llama-cpp,
  versionCheckHook,
  # 既定で使うモデル。
  # GGUFのパスか、Hugging Faceの`<user>/<repo>[:QUANT]`を受け付ける。
  # `null`なら上流の既定のモデルを使う。
  # `--model`で指定すればこの既定値は上書きされる。
  model ? null,
  # 投機的デコーディングに使うドラフトのモデル。
  # 形式は`model`と同じ。
  # 上流はリポジトリ名で指定した既定のモデル以外ではドラフトを自動で付けないので、
  # それ以外の`model`で速度が欲しい場合に指定する。
  # `--draft-model`で指定すればこの既定値は上書きされる。
  draftModel ? null,
}:
let
  # 上流は`mcp<2`を要求するが、nixpkgsのmcpは2系になり、
  # 使っている`streamablehttp_client`が無くなった。
  # 上流が2系に対応するまで、1系の最後の版をこのパッケージの中でだけ使う。
  # 依存は1系の`pyproject.toml`に合わせる。
  # テストは2系の定義に合わせたものなので走らせない。
  mcp = python3Packages.mcp.overridePythonAttrs (old: rec {
    version = "1.30.0";
    src = fetchFromGitHub {
      owner = "modelcontextprotocol";
      repo = "python-sdk";
      tag = "v${version}";
      hash = "sha256-EkmTqsK+vBJcURuwFkhtNJMFgtzgw/7Cd+Fpav4P/ko=";
    };
    dependencies =
      with python3Packages;
      [
        anyio
        httpx
        httpx-sse
        jsonschema
        pydantic
        pydantic-settings
        pyjwt
        python-multipart
        sse-starlette
        starlette
        typing-extensions
        typing-inspection
        uvicorn
      ]
      ++ pyjwt.optional-dependencies.crypto;
    doCheck = false;
    meta = old.meta // {
      changelog = "https://github.com/modelcontextprotocol/python-sdk/releases/tag/v${version}";
    };
  });
in
python3Packages.buildPythonApplication rec {
  pname = "plamo-translate-cli";
  version = "1.2.1";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "pfnet";
    repo = "plamo-translate-cli";
    tag = version;
    hash = "sha256-55Q9uSTMPWVTDpVzGEk4vZOXB+WlIg2dPSpgZZQx1QI=";
  };

  build-system = with python3Packages; [ hatchling ];

  # macOSのMLXの依存は環境マーカで外れるので、Linuxで要るのはこれだけ。
  dependencies =
    with python3Packages;
    [
      httpx
      huggingface-hub
      mcp
      transformers
    ]
    ++ mcp.optional-dependencies.cli;

  # PATHに頼らず使う`llama-server`を固定する。
  # PLaMo 3に対応した`llama-server`はb11960以降が必要なので、
  # 呼び出し側から十分新しいllama.cppを渡す。
  makeWrapperArgs = [
    "--set-default"
    "PLAMO_TRANSLATE_CLI_LLAMA_SERVER"
    (lib.getExe' llama-cpp "llama-server")
  ]
  ++ lib.optionals (model != null) [
    "--set-default"
    "PLAMO_TRANSLATE_CLI_MODEL_NAME"
    model
  ]
  # ドラフトには環境変数が無いので引数で渡す。
  # `--add-flags`は利用者の引数より前に入り、
  # argparseは後に書いた方を採るので利用者の指定が勝つ。
  # Pythonのラッパは`makeWrapperArgs`を空白で分割するので、
  # オプション名と値を別々の`--add-flags`で渡す。
  ++ lib.optionals (draftModel != null) [
    "--add-flags"
    "--draft-model"
    "--add-flags"
    draftModel
  ];

  # 上流のテストはモデルの取得や推論を伴うものが多いので走らせない。
  # Pythonの派生は`doCheck`を`doInstallCheck`へ写すので、
  # `versionCheckHook`を動かすには`doCheck`の方を立てる必要がある。
  doCheck = true;
  pythonImportsCheck = [ "plamo_translate" ];
  nativeInstallCheckInputs = [ versionCheckHook ];
  # ラッパに渡す引数の組み立てが崩れてもビルドと`--version`は通ってしまい、
  # 翻訳を実行するまで気付けない。
  # 推論せずに確かめられるよう、生成されたラッパに値が入っていることを見る。
  postInstallCheck = ''
    wrapper="$out/bin/plamo-translate"
    grep -F -q -- ${lib.escapeShellArg "PLAMO_TRANSLATE_CLI_LLAMA_SERVER"} "$wrapper"
    grep -F -q -- ${lib.escapeShellArg (lib.getExe' llama-cpp "llama-server")} "$wrapper"
  ''
  + lib.optionalString (model != null) ''
    grep -F -q -- ${lib.escapeShellArg "PLAMO_TRANSLATE_CLI_MODEL_NAME"} "$wrapper"
    grep -F -q -- ${lib.escapeShellArg (toString model)} "$wrapper"
  ''
  + lib.optionalString (draftModel != null) ''
    grep -F -q -- ${lib.escapeShellArg "--draft-model ${toString draftModel}"} "$wrapper"
  '';

  meta = {
    description = "PLaMo Translateでローカル翻訳するCLI";
    homepage = "https://github.com/pfnet/plamo-translate-cli";
    license = lib.licenses.asl20;
    mainProgram = "plamo-translate";
  };
}
