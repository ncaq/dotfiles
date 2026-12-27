# logo

`docs/`の図に描くロゴです。

GitHubはMermaidの図を別のオリジンで描画するので、
図からは相対パスではなくデフォルトブランチのrawのURLで参照しています。
ロゴを足したり差し替えたりした時は、
デフォルトブランチへ入るまで図には反映されません。

PNGはGit LFSで管理していて、
rawのURLからは中身ではなくLFSのポインタが返るので、
`media.githubusercontent.com`のURLで参照しています。

- `nixos.svg`: nixpkgsの`nixos-icons`の`nix-snowflake.svg`です。
  [NixOS/nixos-artwork](https://github.com/NixOS/nixos-artwork)のもので、
  ライセンスはCC-BY-4.0です
- `thundermail.svg`: Thunderbirdのリポジトリの
  [mail/themes/shared/mail/icons/lg/thundermail.svg](https://github.com/thunderbird/thunderbird-desktop/blob/main/mail/themes/shared/mail/icons/lg/thundermail.svg)です。
  ライセンスはファイルの先頭に書かれている通りMPL-2.0です
- `garage.svg`: Garageのリポジトリの
  [doc/logo/garage-notext.svg](https://git.deuxfleurs.fr/Deuxfleurs/garage/src/branch/main-v2/doc/logo/garage-notext.svg)です。
  ライセンスはリポジトリと同じAGPL-3.0です
- `openssh.png`: [selfh.st/icons](https://selfh.st/icons/)のOpenSSHのロゴです。
  SVGは配られていないのでPNGです。
  ライセンスはCC-BY-4.0です

以下は[Iconify](https://icon-sets.iconify.design/)から取得しました。
ライセンスは元のアイコンのセットのものです。

- `android.svg`、`cloudflare.svg`、`github-actions.svg`、`ollama.svg`、`postgresql.svg`、`tailscale.svg`、`windows.svg`:
  [gilbarbara/logos](https://github.com/gilbarbara/logos)のものです。
  ライセンスはCC0-1.0です
- `muse.svg`: MetaのAIエージェントのMuseのロゴで、
  [gilbarbara/logos](https://github.com/gilbarbara/logos)の`meta-muse`です。
  ライセンスはCC0-1.0です
- `forgejo.svg`: [Devicon](https://devicon.dev/)のものです。
  ライセンスはMITです
- `mcp.svg`: [Simple Icons](https://simpleicons.org/)の`modelcontextprotocol`に、
  Simple Iconsが定める公式の色の黒を付けて取得しました。
  色が付いていないと`currentColor`で塗られ、どの色になるかが表示する環境に依るためです。
  ライセンスはCC0-1.0です
- `samba.svg`: [Custom Brand Icons](https://github.com/elax46/custom-brand-icons)のものです。
  ライセンスはMITです
- `caddy.svg`、`comfyui.svg`、`home-assistant.svg`、`open-webui.svg`、`stalwart.svg`: [selfh.st/icons](https://selfh.st/icons/)のものです。
  ライセンスはCC-BY-4.0です
- `router.svg`:
  オープンソースのロゴが無いルータに使っている汎用のアイコンです。
  [Material Design Icons](https://pictogrammers.com/library/mdi/)の`router-wireless`に、
  色を付けて取得しました。
  ライセンスはApache-2.0です

汎用のアイコン以外は各社やそれぞれのプロジェクトの商標なので、
それぞれのものを指し示すためだけに使います。
