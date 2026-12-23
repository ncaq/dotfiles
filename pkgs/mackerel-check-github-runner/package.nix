# GitHub Actionsのランナが、GitHubに登録されていてonlineかを確かめる、Mackerelのチェックのコマンド。
#
# `nixos/host/seminar/mackerel.nix`がチェックとして登録する。
#
# ```console
# mackerel-check-github-runner --label "GitHub Runner x64 dotfiles" \
#   --token-file /run/secrets/github-runner-read-pat \
#   --repository ncaq/dotfiles --runner dotfiles-x64-0
# ```
#
# `--runner`は繰り返して、全てのランナを渡す。
# `--api`はテストで偽のAPIへ向けるためのもので、本番では既定の`https://api.github.com`のまま使う。
# GitHubに問い合わせられない時は、ランナの状態が分からないのでUNKNOWNにする。
#
# コンテナにpingが届くだけでは、ランナがジョブを受け取れるかは分かりません。
# コンテナが動いていても、ランナの登録に失敗し続けていればジョブは来ません。
# そこでGitHubのAPIでランナの一覧を引いて、
# ランナが登録されていて`online`であることを確かめます。
# トークンはリポジトリの`Administration`を読めれば足ります。
# ランナの一覧を読むのに、これより狭い権限はありません。
#
# ランナはephemeralで、ジョブが終わるたびに登録し直します。
# 登録し直す数秒の間は登録されていない状態になるので、
# チェックの側で1回の失敗を許して吸収します。
#
# GitHubのAPIは1つのエンドポイントを引くだけなので、標準ライブラリのHTTPで叩きます。
{
  lib,
  buildGoModule,
}:
buildGoModule {
  pname = "mackerel-check-github-runner";
  version = "0.3.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./go.sum
      (lib.fileset.fileFilter (file: file.hasExt "go") ./.)
    ];
  };

  # Goの依存はRenovateの対象から外していて、手で更新します(`renovate.json`)。
  vendorHash = "sha256-5ks6zMdCwEiCeg6zRqRqkBWj/i0bDq1j9cURf5aHzC8=";

  meta = {
    description = "Mackerel check plugin that reports whether the GitHub Actions runners of a container are online on GitHub";
    mainProgram = "mackerel-check-github-runner";
    license = lib.licenses.asl20;
  };
}
