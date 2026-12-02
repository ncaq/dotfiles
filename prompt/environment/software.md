---
name: software
description: Applications the user uses daily on PC and Android, such as the web browser, mail client, text editor, shell, terminal emulator, window manager, password manager, office tools and image editors, and where their configurations are managed. Use when suggesting tools or procedures that should fit the user's environment, or when changing the configuration of one of these applications.
user-invocable: false
---

# よく使うソフトウェア

## webブラウザ

webブラウザにはFirefoxを使っています。

Android環境でもFirefox for Androidを使っています。

## メールクライアント

メールクライアントにはThunderbirdを使っています。

Android環境でもThunderbird for Android(現状の中身はK-9 Mailと同じだけど)を使っています。

メールの電子署名にはPGPを使っています。

GnuPGで管理している鍵をThunderbirdのOpenPGP機能でPCでもAndroid環境でも使っています。

## テキストエディタ

テキストエディタにはEmacsを使っています。
設定は、
[ncaq/.emacs.d: My Emacs config](https://github.com/ncaq/.emacs.d)
で管理されています。
`~/.emacs.d`に`git clone`されています。

## シェル

シェルにはZshを使っています。
設定は、
[ncaq/.zsh.d](https://github.com/ncaq/.zsh.d)
で管理されています。
`~/.config/zsh/.zsh.d`に`git clone`されています。

## ターミナルエミュレータ

ネイティブNixOS環境ではAlacrittyを使っています。

Windows上のWSL2環境ではWindows Terminalを使っています。
本当はこちらもAlacrittyに移行したいのですが、
Claude Code上の日本語変換のウィンドウ表示が崩れてしまうため、
Windows Terminalをまだ使い続けています。

## ウィンドウマネージャ

NixOS環境では[XMonad](https://xmonad.org/)を使っています。
設定は、
[ncaq/.xmonad](https://github.com/ncaq/.xmonad)
で管理されています。
`~/.xmonad`に`git clone`されています。

## パスワードマネージャ

PCでは[KeePassXC](https://keepassxc.org/)を使っています。

Androidでは[KeePassDX](https://github.com/Kunzisoft/KeePassDX)を使っています。

KeePassのデータベースファイルはマスタデータです。

Firefoxのパスワードマネージャはキャッシュとして使っていて、
そのまま入力できる簡単なフォームならFirefoxに入力を任せています。

## オフィススイート

私はあまり積極的にオフィススイートを使うことはありません。
内部構造が見えにくいツールは苦手なので。

印刷やプレゼンテーションが必要な時は、
Markdownで書いて、
[ncaq/pppset: pandoc-page-preset](https://github.com/ncaq/pppset)
のような自分のPandocの設定を使ってTeXファイルに変換して、
[LuaTeX-ja](https://texwiki.texjp.org/?LuaTeX-ja)を使ってPDFに変換するほうが好みです。

しかし既に何かしらのツールが吐き出した、
スプレッドシート向けデータを手っ取り早く軽く編集したいときとか、
本当にちょっとした印刷データを作りたい時などはわざわざTeXを持ち出すのは大がかりすぎます。

そういう時はローカルではLibreOfficeを使っています。

既にそこにあるドキュメントではGoogle WorkspaceのGoogle DocsやGoogle Sheetsを使うことがあります。

Microsoft Officeは自分は契約していないので基本的には使いません。

## 画像編集

GIMPかInkscapeを使っています。
