# gpg-earendel

GnuPGの鍵束の管理を助けるコマンドです。

主鍵をUSBメモリのような普段は繋がないところに仕舞っておき、
そこから副鍵を発行したり、
鍵の状態をdotfilesへ書き残したりする、
手間のかかる作業を肩代わりすることを目指しています。

背景と大まかな構想は[#1949](https://github.com/ncaq/dotfiles/issues/1949)にあります。

## 状態

できることは少しずつ足していきます。

## 使い方

### `json`

公開鍵のファイルを読み、
中身をJSONにして隣へ書き出します。

```console
gpg-earendel json key/ncaq-public-key.asc
```

この例では`key/ncaq-public-key.json`を書き出します。

ASCII Armorの公開鍵は人間には読めず、
機械で読むにもgpgでの変換が要ります。
JSONにしておけば検索して読めて、
Nixからも純粋な関数で鍵を仕分けられます。

以下のような情報を書き出します。

- 主鍵と副鍵のフィンガープリント、keygrip、アルゴリズム、能力、作成日時と有効期限、失効
- 認証の能力を持つ鍵のSSHの公開鍵。
  失効した鍵では書き出さず、`null`にします
- SSHの公開鍵を`authorized_keys`にそのまま書ける1行。
  SSHはOpenPGPの有効期限を見ないので、
  鍵自身と主鍵の有効期限のうち早い方を`expiry-time`に付けます
- ユーザIDと、そのアルゴリズムの優先順位
- 署名の種類、検証の結果、発行者、失効の理由

読むのは一時的なディレクトリに作った鍵束で、
普段の鍵束には触りません。
同じ公開鍵からは同じJSONができるように、
期限切れや信用度のように実行した日時や手元の鍵束で変わる値は書き出しません。

#### 別の主鍵が証明した鍵

別の主鍵がユーザIDを証明した鍵を読むと、
その証明の署名は`class`が`genericCertification`のような証明になり、
`issuerFingerprint`に証明した主鍵のフィンガープリントが入ります。

証明した主鍵の公開鍵が同じファイルに無いと、
署名を検証できないので、
`check`は`missingKey`に、`issuerUserId`は`null`になります。
検証したい時は`--verify-with`でその公開鍵のファイルを渡します。

```console
gpg-earendel json --verify-with key/ncaq-public-key.asc key/foo-public-key.asc
```

`--verify-with`のファイルは検証のためだけに読み、
書き出すのは`key/foo-public-key.json`に`key/foo-public-key.asc`の証明書だけです。
証明が検証できれば`check`は`good`に、
`issuerUserId`は証明した主鍵の主のユーザIDになります。
`--verify-with`は何度でも書けます。

そのため同じ公開鍵からでも、
`--verify-with`に何を渡したかで`check`と`issuerUserId`が変わります。
JSONを生成し直す時は、前と同じファイルを`--verify-with`に渡してください。

`--verify-with`のファイルに読む対象と同じ証明書があると止まります。
同じ証明書は鍵束で1つに合わさるので、
`--verify-with`の側にだけある署名や失効まで書き出してしまうためです。

同じ理由で、`--verify-with`のファイルは読む対象とは別の空の鍵束へ一度取り込み、
主鍵に結び付いた証明書だけを書き出し直してから使います。
`--verify-with`のファイルは書いた順に取り込み、
それまでに取り込んだ証明書に合わさらない失効証明書があると、
gpgが取り込みに失敗するので止まります。
先に書いた`--verify-with`のファイルの鍵の失効証明書は、その鍵に合わさって止まりません。
