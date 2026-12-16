# stalwart-mcp - MCP server for Stalwart Mail Server
# https://github.com/webpatser/stalwart-mcp
# StalwartへJMAPで接続するMCPサーバです。
# 管理APIを使わずアカウント本人の資格情報だけで動きます。
#
# 上流はGitHub Releasesにバイナリを置いていないので、
# タグのソースをビルドします。
{
  lib,
  rustPlatform,
  fetchFromGitHub,
  pkg-config,
  aws-lc,
  cacert,
  coreutils,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "stalwart-mcp";
  version = "1.3.0-2";

  src = fetchFromGitHub {
    owner = "webpatser";
    repo = "stalwart-mcp";
    tag = "v${finalAttrs.version}";
    hash = "sha256-1iWrvRWovdWKbwL4ThVkI5te1IzKtT3IXxfQO7xdNNE=";
  };

  cargoHash = "sha256-K9hrThTfwuNx4fXirckeciZYlJ6/0wyS1HvceLnhPPo=";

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
