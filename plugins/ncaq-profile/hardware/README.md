# ハードウェア情報の更新手順

`skills/hardware/SKILL.md`に貼るハードウェア情報を最新にする手順です。
スキルを読むだけの時には不要なので、
スキルとは分けてここに置いています。

## PC

対象のホストで以下のコマンドを実行すると、
fastfetchでハードウェア情報をMarkdownのリストとして出力します。
出力をそのホストの節へ貼り付けます。

```console
pc-fetch-hardware
```

コマンドの実装とfastfetchの設定は`pkgs/pc-fetch-hardware`にあります。

## スマートデバイス

USBデバッグを許可した端末をPCに繋いで以下のコマンドを実行すると、
adbを通して端末の情報をMarkdownのリストとして出力します。
出力をその端末の節へ貼り付けます。

```console
android-fetch-hardware
```

コマンドの実装は`pkgs/android-fetch-hardware`にあります。
