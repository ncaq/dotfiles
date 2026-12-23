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

### `issue`

主鍵の秘密鍵を置いている鍵束で副鍵を発行し、
holderへ割り当てます。

```console
gpg-earendel issue \
  --homedir /mnt/usb/.gnupg \
  --holder bullet \
  --capability sign \
  --capability auth \
  --output /mnt/usb/bullet.asc \
  key/ncaq-public-key.asc
```

この例では署名の副鍵と認証の副鍵を1つずつ発行します。
`--capability`は1つにつき副鍵を1つ発行するので、
署名の鍵だけ、認証の鍵だけを配ることもできます。

発行した後に以下を書き換えます。

- 引数の公開鍵のファイル
- その隣のJSON。`json`と同じものです
- 同じディレクトリの`holders.json`。holderの鍵の後ろへ発行した副鍵を足します

別の主鍵が証明した鍵に使う時は、
`json`と同じ`--verify-with`を渡してください。

`holders.json`は細かい整形を合わせずに書き出すので、
コミットの前に`nix fmt`で整形してください。

holderが既に持っている鍵は外しません。
外す手順は`key/README.md`に書いています。

`--output`を付けると、
最後に`export`と同じようにholderの秘密鍵を書き出します。

既定では2年で期限の切れるRSA 4096の副鍵を発行します。
`--algorithm`と`--expire`で変えられます。

#### 暗号の副鍵

暗号の副鍵は発行せず、
全てのholderで共通のものを使います。

`--with-encrypt`を付けると、
証明書にある失効も期限切れもしていない暗号の副鍵を全てholderへ割り当てます。
暗号の副鍵が複数ある時は全てが対象です。
まだどのholderにも配っていない暗号の副鍵も、
`--adopt`に書かずに割り当てられます。

#### 失効した副鍵と期限の切れた副鍵

失効した副鍵と期限の切れた副鍵は、
無いものとして扱います。
割り当ても書き出しもせず、
どのholderにも載っていなくても発行を止めません。
期限は実行した時の時刻と比べます。

#### 新しいholder

`holders.json`に載っていないholderを指定すると、
書き間違いとして止まります。
新しく足す時は`--create-holder`を付けてください。

#### 途中で止まった時

副鍵は1つ足すたびにファイルへ書き残しますが、
足してから書き残すまでの間に止まると、
どのholderにも載っていない副鍵が主鍵の鍵束に残ります。
次の`issue`はそれを見つけると新しく足さずに止まるので、
`--adopt`にフィンガープリントを渡してholderへ割り当てるか、
失効させてください。

```console
gpg-earendel issue \
  --homedir /mnt/usb/.gnupg \
  --holder bullet \
  --adopt <フィンガープリント> \
  key/ncaq-public-key.asc
```

#### 主鍵の鍵束が古い時

公開鍵のファイルにあるものが主鍵の鍵束に無い時も止まります。
主鍵の鍵束の古い写しを繋いだ時に起きます。
副鍵に限らず、
ユーザIDや失効や他の鍵による証明も対象です。
`export`も同じ検査をします。

#### 同時に実行した時

`issue`と`export`と`publish`は、
ユーザごとに1つのロックを取ってから動きます。
このうちのどれかが動いている間は、
他のものも待たずに止まります。
`publish`の実行中に`issue`を始めた時も止まります。
ロックのファイルは`~/.local/state/gpg-earendel/lock`に置きます。

#### パスフレーズ

主鍵のパスフレーズはpinentryで1回だけ聞き、
gpgへは`--pinentry-mode loopback`で渡します。
画面があればQtの、
無ければcursesのpinentryを使います。
moshやtmuxの中のように、
`DISPLAY`が残っていても画面へ繋がらない時は、
Qtのpinentryが起動できないのでcursesのものへ切り替えます。
`--pinentry`で他のプログラムを選べます。
画面へ繋がる環境でcursesのものを使いたい時も、
`--pinentry pinentry-curses`と指定します。

受け取ったパスフレーズは、
鍵束を書き換える前に正しいかを確かめます。
誤っていれば聞き直します。

#### 鍵束のagent

`--homedir`の鍵束のagentを自分で起動し、
終わる時に止めます。
普段の鍵束とそのagentには触りません。

### `export`

`holders.json`でholderが持っていることになっている副鍵の秘密鍵を、
主鍵の鍵束からファイルへ書き出します。

```console
gpg-earendel export \
  --homedir /mnt/usb/.gnupg \
  --holder bullet \
  --output /mnt/usb/bullet.asc \
  key/ncaq-public-key.asc
```

何を配るかは`holders.json`が決めるので、
何度実行しても同じ鍵を書き出します。
`issue`の書き出しをやり直す時や、
後から配り直す時に使います。

書き出したファイルは本人しか読めない権限になります。
既にあるファイルは上書きしません。

書き出した秘密鍵は、
主鍵と同じパスフレーズで保護されたままです。
配った先でパスフレーズを外す手順は`key/README.md`に書いています。

holderが持っている鍵のうち、
他の証明書の鍵と主鍵と、
失効した副鍵と期限の切れた副鍵は書き出しません。

### `publish`

公開鍵を、
宣言しておいた送り先へ配ります。

```console
gpg-earendel publish key/certificates.json
```

元にするのは公開鍵のファイルだけです。
主鍵の鍵束もパスフレーズも要らないので、
USBメモリを外した後でも、
副鍵をいくつか発行した後にまとめてでも実行できます。

#### 宣言

どの証明書をどこへ配るかは、
引数ではなく`certificates.json`だけで決めます。

```json
{
  "certificates": {
    "ncaq": {
      "publicKey": "ncaq-public-key.asc",
      "destinations": ["github", "keybase", "keys.openpgp.org"]
    }
  }
}
```

`publicKey`の相対パスは`certificates.json`のあるディレクトリから辿ります。
`destinations`に書けるのは以下の3つです。

- `github`: GitHubのアカウントに登録するGPG鍵
- `keybase`: Keybase
- `keys.openpgp.org`: keys.openpgp.org

#### 既に同じなら何もしない

どの送り先でも、
送る前に載っているものを取ってきて公開鍵のファイルと比べます。
公開鍵のファイルにあるものが全て載っていれば何もしません。
何度実行しても同じ結果になります。

`--dry-run`を付けると、
比べるだけで何も送りません。

```console
gpg-earendel publish --dry-run key/certificates.json
```

1つの送り先で失敗しても残りの送り先へは配り、
最後に失敗として終わります。

#### GitHub

GitHubとのやり取りは`gh`に任せるので、
`gh`に`admin:gpg_key`の権限が要ります。

公開鍵は消してから登録し直すので、
その間は、
その証明書の署名が`Unverified`になります。
登録に失敗した時は、
消した古い公開鍵を登録し直してから失敗を伝えます。

#### Keybase

`keybase pgp update`は、
公開鍵をファイルからではなく普段の鍵束から読んで送ります。
鍵束に公開鍵のファイルにあるものが無ければ、
古いものを送ってしまうので送らずに止まります。
先に`./install.sh`で公開鍵を鍵束へ反映してください。

更新できるのは、
既にKeybaseに載っている証明書だけです。
載っていない証明書では、
載せようとせずに止まります。
最初の一度は`keybase pgp select`で載せてください。

#### keys.openpgp.org

公開鍵のファイルをHTTPで直接送ります。
確認の済んでいないメールアドレスがあれば知らせます。
確認のメールを受け取るには、
[keys.openpgp.org](https://keys.openpgp.org/upload)から一度手で送ってください。

keys.openpgp.orgは、
他の鍵による証明と、
確認の済んでいないメールアドレスのユーザIDを除いて返すので、
以下のように比べます。

- 他の鍵による証明は、違いとして数えません
- 確認の済んでいないアドレスがある間は、毎回送り直します。
  送るたびに確認が済んでいないことを知らせます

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
`--verify-with`のファイルは書いた順に取り込み、
それまでに取り込んだ証明書に合わさらない失効証明書があっても止まります。
先に書いた`--verify-with`のファイルの鍵の失効証明書は、その鍵に合わさって止まりません。
