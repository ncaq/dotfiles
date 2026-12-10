# ComfyUI

bulletのNixOS Containersで動かしているComfyUIの設定です。
このディレクトリ以下のファイルを編集する時の、
複数のファイルにまたがる決まりをここに書きます。

個々のファイルやノードに固有の理由は、
これまで通りそのファイルの冒頭や対象の直前のコメントに書きます。
ここへ書くのは何度も繰り返し書くことになる汎用的な方針だけです。

## 構成

- カスタムノードの本体は`pkgs/comfyui-*`にあり、
  `custom-node.nix`はどれをどのディレクトリ名で置くかだけを決めます。
  自作のノードは`pkgs/comfyui-ncaq-nodes`にあります。
- モデルは`model.nix`へ宣言してNix storeから配置します。
- ワークフローは`workflow/`の各モジュールが、
  UI形式のJSONをNix式で`local.comfyui.workflows.<名前>`として宣言します。
  共有部品は`workflow/lib/`にあります。

## ワークフローの追加

`workflow/`へモジュールを1つ置けば、
ComfyUIへの配置と`comfy-<名前>`のコマンドと評価時の検証が全て付いてきます。
他のファイルへ何かを書き足す必要はありません。

例外は、`workflow/lib/widget.nix`の`widgetNames`に無いノード型をApp Modeの入力が指す時です。
その型のウィジェット名を`widgetNames`へ書き足します。

## ノードの書き方

- `widgets_values`の並びは、
  ノード定義の`INPUT_TYPES`のウィジェットの順に一致させます。
  ComfyUIのノード定義は評価時に参照できないので、
  動いているComfyUIの`/object_info`で確かめてください。
  カスタムノードの定義に合わせた時は、
  合わせたパッケージの版をコメントに書いておきます。
- ノード型を差し替えるとウィジェット名が変わることがあるので、
  App Mode(`linearData`)の入力が指す名前も合わせて直します。
- `workflow/validate.nix`が評価時に以下を検証します。
  手で全体を見直さずに、検証に引っかかった所を直してください。
  - ノードIDとリンクIDの重複
  - `order`の重複と依存への逆行
  - ノードの位置の重なり
  - App Modeの入力が指すウィジェット名

## プロンプトの入力欄

人が自由に文を書く欄は、
自作の`TranslateTextToEnglish`を通して英語にしてからモデルへ渡します。
日本語で書けば翻訳され、
ASCIIだけの英語ならそのまま通ります。

翻訳した欄を持つワークフローには、
最終的なプロンプトを表示する`PreviewAny`を置いて、
意図と違う訳になっていないかを実行時に確かめられるようにします。

例外は`qwen-edit`のような指示ベースの画像編集です。
指示文は翻訳ではなく自作の`RewriteEditPrompt`で英文の編集命令へ書き換えて、
翻訳は書き換えに失敗した時の退避先にします。

## img2imgの強さ

入力画像を元に描き直すワークフローでは、
元画像を残す強さをdenoiseではなく、
KSamplerAdvancedの`start_at_step`で指定します。
全ステップのどこから流すかという指定なので、
大きいほど元画像が残り、
実行するステップ数もその分だけ減ります。
強さとステップ数が連動するので、
強さを変えてもステップ数を付け替えずに済みます。

denoiseから値を求める時は`workflow/lib/builder.nix`の`startStepForDenoise`を使います。

hires fixやFaceDetailerのように、
決まった強さで流し直すだけの処理は対象外です。
`KSampler`のdenoiseと`stepsForDenoise`のままにします。

## 動画の出力

動画は自作の保存ノードでSVT-AV1 losslessの映像のWebMとして保存します。
8-bit RGBから10-bit YUV 4:2:0へ色変換した後の映像を可逆圧縮するので、
元のRGB画像に対する厳密な可逆圧縮ではありません。

## 確かめ方

- 評価時の検証は`./check.sh`で走ります。
  `workflow/lib/`の関数自体のテストは各ファイルの末尾の`assert`にあります。
- 適用後に実際に生成を試す時は`comfy-<名前>`のコマンドを使えます。
  ComfyUIのAPIはホストの`[::1]:8188`で待ち受けています。
- コンテナの中のログは`machine-log comfyui`で読みます。
