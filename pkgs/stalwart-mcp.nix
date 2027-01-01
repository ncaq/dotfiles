{
  lib,
  rustPackages_1_100,
  fetchFromGitHub,
  pkg-config,
  aws-lc,
  cacert,
  coreutils,
}:
let
  # 上流はRust 1.100以降を要求します。
  # nixpkgsの既定の`rustPlatform`は1.99なので、1.100を明示します。
  inherit (rustPackages_1_100) rustPlatform;
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "stalwart-mcp";
  version = "1.4.0-2";

  src = fetchFromGitHub {
    owner = "webpatser";
    repo = "stalwart-mcp";
    tag = "v${finalAttrs.version}";
    hash = "sha256-ebj8Ax920GK76H62nSz8K63951CGXrfVdRYMzNinaqo=";
  };

  cargoHash = "sha256-Wo/FeTq/YFgCQ7tYWBOnJbldTxrUc7kZjQ7TsOwIVC8=";

  # `jsonwebtoken`の`aws_lc_rs`の機能が依存に`aws-lc-sys`を入れます。
  # nixpkgsのcargoのセットアップフックは`AWS_LC_SYS_USE_SYSTEM`を立てて、
  # 同梱のAWS-LCをビルドせずにシステムのものを探させるので、
  # nixpkgsの`aws-lc`をpkg-configで見つけさせます。
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ aws-lc ];

  # reqwestはクライアントを作る時点でルート証明書を読み込み、
  # 1つも無いと作成に失敗します。
  # サンドボックスには証明書が無く、JMAPのクライアントを作るテストが落ちます。
  nativeCheckInputs = [ cacert ];

  # 偽のJMAPサーバへ繋ぐテストが`password_command`に`/bin/echo`を使います。
  # サンドボックスに`/bin/echo`は無く、全アカウントの接続に失敗して落ちます。
  # テストのコードなので、配るバイナリにstoreパスは入りません。
  postPatch = ''
    substituteInPlace src/mcp/mod.rs \
      --replace-fail '"/bin/echo", "test"' '"${lib.getExe' coreutils "echo"}", "test"'
  '';

  meta = {
    description = "MCP server for Stalwart Mail Server: privacy-preserving AI access to mail, calendar, and contacts via JMAP";
    homepage = "https://github.com/webpatser/stalwart-mcp";
    changelog = "https://github.com/webpatser/stalwart-mcp/blob/v${finalAttrs.version}/CHANGELOG.md";
    license = lib.licenses.agpl3Only;
    mainProgram = "stalwart-mcp";
  };
})
