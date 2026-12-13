# plugins

Claudeのプラグインを置くディレクトリです。
リポジトリ直下の`.claude-plugin/marketplace.json`で、
このリポジトリ自体をmarketplaceとして公開しています。

みんなに役立つことを目指す汎用のプラグインは[konoka](https://github.com/ncaq/konoka)に置きます。
ここには自分の個人的な事情に依存するものだけを置きます。

## 配布先

- claude.ai: GitHubのmarketplaceとして`ncaq/dotfiles`を登録して、リポジトリの更新に追従させます
- Claude Code、OpenCode: `home/core/llm-skill.nix`でソースのパスから直接読み込みます

## ファイルはNixで生成しない

claude.aiはリポジトリに置かれたファイルをそのまま読むので、
スキルの中身はNixで生成せずに静的なファイルとしてコミットします。

## 常に読ませるプロンプトとの分担

全ての応答に関わる決まりは`prompt/`に置いて常に読ませます。
特定の場面でしか要らない情報はここにスキルとして置いて、
必要な時だけ読ませます。
スキルの機構を持たないサービス向けには、
`prompt/default.nix`がスキルの本文も連結したプロンプトを作ります。
