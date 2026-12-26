# GPG鍵の運用方法

## 前提知識

鍵のフィンガープリントや鍵IDやkeygripは、
このディレクトリの`*-public-key.json`を唯一の情報源にしています。
どれも同じ名前の`*-public-key.asc`から`gpg-earendel`で生成したものです。
Nixのモジュールも以下の手順も、
値を書き写さずにJSONから読みます。

自分の主鍵の証明書は[ncaq-public-key.asc](./ncaq-public-key.asc)です。
それ以外の証明書は、
後で書く独立した主鍵を持つ環境のものと、
[他者の公開鍵](#他者の公開鍵)です。

以下の手順では自分の主鍵のフィンガープリントを`fingerprint`という変数に入れておきます。

```zsh
fingerprint=$(jq -r '.certificates[0].primaryKey.fingerprint' ~/dotfiles/key/ncaq-public-key.json)
```

## 秘密鍵の隔離(gpg-vault)

NixOSホストでは、
秘密鍵をgpg-vaultで通常ユーザから隔離しています。
仕組みと使い方は[pkgs/gpg-vault/README.md](../pkgs/gpg-vault/README.md)に書いています。
以下の手順のうちNixOSホストで秘密鍵を管理する操作は、
そこに書いている通りgpg-vaultユーザとして実行します。

## 鍵の構成

自分の主鍵の副鍵には、
全てのholderで共通のものと、
holderごとに別のものがあります。

- 暗号副鍵: 全てのholderで共通
- 署名副鍵と認証副鍵: 共通のものと、holderごとに発行したもの

どの副鍵がどちらなのかは、
`ncaq-public-key.json`と`holders.json`を見れば分かります。

共通の副鍵を配らない環境は、
[独立した主鍵を持つ環境](#独立した主鍵を持つ環境)の通り自分の主鍵とは別の主鍵を持ちます。

どの環境がどの鍵の秘密鍵を持っているかは`holders.json`に書いています。
モジュールからは`holder-module.nix`の`local.keyHolder`オプションで読みます。
sshを受け入れるholderは`nixos/core/ssh.nix`の`local.ssh.acceptedHolders`で名前を並べているので、
新しいholderからsshを受け入れる時はそちらにも足してください。

### 暗号副鍵を共通にしている理由

データを送る側からするとどの暗号鍵に向けて暗号化すれば良いか分からなくなるため、
普通の個人運用ではほぼメリットがありません。

### 署名副鍵と認証副鍵をholderごとに分ける理由

これから発行する署名副鍵と認証副鍵は、
holderごとに別のものにして、
署名と認証も別の副鍵に分けます。
既に配っている共通の副鍵は、
そのまま使い続けます。

holderごとに分けておけば、
ある端末の鍵が漏れた時にその端末の副鍵だけを失効させられます。
署名と認証を別の副鍵にしておけば、
片方だけを配ることもできます。

`gpg-earendel`が発行と記録を肩代わりし、
どのholderがどの鍵を持っているかも`holders.json`から機械的に引けるので、
分けても管理の手間は増えません。

### 副鍵のアルゴリズムと有効期限

これから発行する署名副鍵と認証副鍵は、
2年で期限の切れるRSA 4096にします。
対量子のアルゴリズムはOpenPGPの実装の足並みがまだ揃っておらず、
楕円曲線は脆弱である可能性が研究機関によって示唆されているためです。
2年後に対量子のアルゴリズムへ移れることを見込んで、
有効期限を短めにしています。

## 副鍵はパスフレーズなし

副鍵のパスフレーズはセキュリティ向上にあまり寄与しないと判断しています。

まず主鍵はUSBメモリに隔離済みで物理的に保護されています。

ラップトップPCやサーバはディスク暗号化済みで物理アクセスへの防御があります。

パスフレーズをパスワードマネージャに保存した場合、
パスワードマネージャによって一応暗号化されているとは言え、
同じマシンのディスクに保存されることになります。

攻撃者が秘密鍵ファイルにアクセスできる状態なら、
同じマシンのパスワードマネージャやメモリ上のキャッシュにもアクセスできる可能性が高いです。

パスフレーズによるセキュリティはパスフレーズを脳内に記憶している前提のモデルであり、
パスワードマネージャからコピペする運用ではその前提が崩れます。
そして私が脳内に記憶できる程度のパスフレーズは脆弱です。
結果としてセキュリティ上の意味はほぼないのに手間だけ増える状態になってしまいます。

## 新しい端末への副鍵の配布方法

新しい端末には、
[副鍵の更新手順](#副鍵の更新手順)の通りに、
その端末のholderの副鍵を主鍵の鍵束で発行して配ります。
主鍵をインポートする必要はありません。

書き出した秘密鍵は、
主鍵の入っているUSBメモリでそのまま運びます。
USBメモリを使えない場面はまだ遭遇していませんが、
ネットワークと一時的な公開鍵暗号システムを使って転送する方法が考えられます。
その場面に遭遇したら追記します。

## 副鍵の更新手順

副鍵の有効期限が近づいた場合や、
新しい副鍵に更新する場合の手順です。

### 副鍵生成

主鍵が保存されているUSBメモリをマウントし、
`gpg-earendel`で副鍵を発行します。

```zsh
usb=/mnt/<USBメモリ>
holder=<副鍵を配るholderの名前>
nix run ~/dotfiles#gpg-earendel -- issue \
  --homedir "$usb/.gnupg" \
  --holder "$holder" \
  --capability sign \
  --capability auth \
  --output "$usb/$holder-subkeys-secret.asc" \
  ~/dotfiles/key/ncaq-public-key.asc
```

署名副鍵と認証副鍵を1つずつ発行して、
holderが持っている副鍵の秘密鍵を`--output`のファイルへ書き出します。

新しいholderには`--create-holder`を、
暗号副鍵も配るholderには`--with-encrypt`を付けます。
片方の能力の副鍵だけを配る時は、
その`--capability`だけを書きます。

主鍵のパスフレーズはpinentryで聞かれます。
`GNUPGHOME`を書き換える必要はありません。

書き出しだけをやり直す時は`export`を使います。

```zsh
nix run ~/dotfiles#gpg-earendel -- export \
  --homedir "$usb/.gnupg" \
  --holder "$holder" \
  --output "$usb/$holder-subkeys-secret.asc" \
  ~/dotfiles/key/ncaq-public-key.asc
```

途中で止まった時の扱いなどの詳しい動作は、
[pkgs/gpg-earendel/README.md](../pkgs/gpg-earendel/README.md)に書いています。

### 古い副鍵を外す

古い副鍵をholderから外す時は、
[holders.json](./holders.json)を手で書き換えます。
失効させた副鍵は消し忘れても持っていないものとして扱われますが、
読みやすさのために消しておきます。

期限の切れていない副鍵をどのholderからも外す時は、
先に主鍵の鍵束で失効させます。
失効も期限切れもしていない副鍵がどのholderにも載っていないと、
`issue`は前の発行が途中で止まったものと見分けられずに止まるためです。
期限の切れた副鍵は、
失効させなくても`issue`を止めません。

失効はまだ`gpg-earendel`が肩代わりしないので、
gpgで行います。
gpg-vaultの`no-autostart`はUSBメモリの鍵束にも効くので、
agentを先に起動します。

```zsh
gpgconf --homedir "$usb/.gnupg" --launch gpg-agent
gpg --homedir "$usb/.gnupg" --pinentry-mode loopback --edit-key "$fingerprint"
```

```console
gpg> key <失効させる副鍵の番号>
gpg> revkey
gpg> save
```

```zsh
gpgconf --homedir "$usb/.gnupg" --kill gpg-agent
```

失効は、
次に`issue`を実行した時に[ncaq-public-key.asc](./ncaq-public-key.asc)へ書き出されます。

### 端末にimport

副鍵を配る端末にUSBメモリを繋いで、
副鍵生成で書き出したファイルをgpg-vaultユーザとしてimportします。
発行したのとは別の端末で実行することが多いので、
ファイルの場所は変数に頼らずに書きます。

```zsh
sudo -u gpg-vault env GNUPGHOME=/var/lib/gpg-vault/.gnupg \
  gpg --pinentry-mode loopback --import \
  < /mnt/<USBメモリ>/<holderの名前>-subkeys-secret.asc
```

importした後は、
USBメモリから書き出したファイルを消します。

パスフレーズを削除します。

```zsh
sudo -u gpg-vault env GNUPGHOME=/var/lib/gpg-vault/.gnupg \
  gpg --pinentry-mode loopback --edit-key ncaq@ncaq.net
```

```console
gpg> passwd
```

1. 現在のパスフレーズを入力
2. 新しいパスフレーズは空にして決定

```console
gpg> save
```

動作確認。

```zsh
sudo systemctl restart gpg-vault-agent.service
echo "test" | gpg --sign --armor
```

### dotfiles更新

[ncaq-public-key.asc](./ncaq-public-key.asc)とそのJSONと[holders.json](./holders.json)は、
`gpg-earendel issue`が書き換えています。

gitやメールの署名に使う副鍵はholderが持っている鍵とメールアドレスから、
SSH認証に使う副鍵はholderが持っている鍵の能力から自動で選ばれるので、
他に書き換えるところはありません。
コミットしてPRを作ってマージしてください。

その後`./install.sh`を実行して、
端末の鍵を更新してください。

最後に[公開鍵の配布](#公開鍵の配布)を行ってください。

## 独立した主鍵を持つ環境

コーディングエージェントのVMのように、
共通の副鍵を配りたくないけれど署名はさせたい環境には、
自分の主鍵とは別の主鍵を持たせます。

自分の主鍵の副鍵にしないのは、
副鍵を作るには主鍵と副鍵の秘密鍵を同じ場所に揃える必要があり、
オフラインに隔離した主鍵か環境の中の秘密鍵のどちらかを動かすことになるためです。
代わりに環境の主鍵のユーザIDを自分の主鍵で証明して、
信頼の輪に入れます。

このような環境はどれもイレギュラーで、
ある環境で通用したやり方が他の環境でも通用するとは限りません。
以下は指針なので、
迎え入れるたびに環境に合わせて見直してください。

### 鍵の形

- 秘密鍵は環境の中で生成し、環境の外へ出しません
- 主鍵は証明書の発行専用(cert)にして、署名副鍵を別に作ります。
  自分の主鍵と同じ構成にすると運用を揃えられるためです
- 無人で署名するのでパスフレーズは付けず、
  代わりに有効期限を短めにします
- ユーザIDのメールアドレスは自分のものと揃え、
  名前のコメントで環境を見分けます

メールアドレスを揃えるのは、
エディタの機能でコミットしてもアドレスを変えないのと同じで、
道具が何であれ人間の判断で人間の名前で出すものだからです。
コメントは鍵束の中で見分けやすくするためだけのものです。
人間が作ったものと区別したい時は、
主鍵のフィンガープリントで見分けます。

### 迎え入れる手順

環境の中で書き出した公開鍵を`key/<名前>-public-key.asc`に置きます。
環境の主鍵のフィンガープリントは、
持ってきたファイルからではなく環境の中で`gpg --fingerprint`を実行して控えます。

```zsh
name=<名前>
other=<環境の中で控えた主鍵のフィンガープリント>
```

USBメモリの鍵束に取り込む前に、
持ってきたファイルの主鍵のフィンガープリントが`$other`と一致することを確かめます。
持ってくる途中ですり替えられていても`gpg --import`は成功するので、
ここで照合して、一致しなければ先へ進みません。

```zsh
gpg --show-keys --with-fingerprint ~/dotfiles/key/$name-public-key.asc
```

自分の主鍵が保存されているUSBメモリをマウントし、
`GNUPGHOME`を設定して、
その鍵束のagentを起動します。
gpg-vaultの`no-autostart`は`GNUPGHOME`を変えたgpgにも効くので、
自分で起動しないとgpgが「agentが動いていない」と言って止まります。

```zsh
export GNUPGHOME=/mnt/<USBメモリ>/.gnupg
gpgconf --kill gpg-agent
gpgconf --launch gpg-agent
```

公開鍵を取り込み、
自分の主鍵でユーザIDを証明して書き出します。
他のサービスからも見えるように、
`lsign`ではなく書き出せる証明にします。
pinentryはどの環境にも入れていないので、
`--pinentry-mode loopback`でgpg自身にパスフレーズを入力します。
USBメモリの`GNUPGHOME`には、
普段の`~/.gnupg/gpg.conf`の`pinentry-mode`の設定が効かないので、
オプションで明示します。
効かないのは鍵束ごとの`gpg.conf`で、
全体の`/etc/gnupg/gpg.conf`は効いたままです。

```zsh
gpg --import ~/dotfiles/key/$name-public-key.asc
gpg --pinentry-mode loopback --default-key "$fingerprint" --quick-sign-key "$other"
gpg --check-signatures "$other"
```

`--check-signatures`の出力に自分の主鍵による`sig!`があることを確かめてから、
書き出して鍵束から消します。
パスフレーズの誤りなどで証明が失敗していれば、書き出しへ進みません。
そのまま書き出すと、
`*-public-key.asc`が自分の主鍵の証明の無い公開鍵で上書きされ、
続く`--delete-keys`で鍵束からも消えるためです。
`$other`の指定を誤っていれば、
何も出力されずに空のファイルで上書きされます。

```zsh
gpg --export --armor "$other" > ~/dotfiles/key/$name-public-key.asc
gpg --batch --yes --delete-keys "$other"
```

USBメモリの鍵束のagentを止めてから、
`GNUPGHOME`を元に戻してUSBメモリをアンマウントします。
先に`GNUPGHOME`を戻すと、
止める相手が普段の鍵束のagentになり、
USBメモリの鍵束のagentが残ります。

```zsh
gpgconf --kill gpg-agent
unset GNUPGHOME
```

JSONを生成します。
`--verify-with`に自分の公開鍵を渡さないと、
自分の主鍵による証明を検証できず、
証明の`check`が`good`として記録されません。

```zsh
nix run ~/dotfiles#gpg-earendel -- json \
  --verify-with ~/dotfiles/key/ncaq-public-key.asc \
  ~/dotfiles/key/$name-public-key.asc
```

その上で以下を更新します。

- `holders.json`に環境のholderを足し、主鍵と署名副鍵のフィンガープリントを書く
- 環境の構成で`local.keyHolder.name`にholderの名前を設定する
- `home/core/gpg.nix`の`publicKeys`に公開鍵を足す
- [certificates.json](./certificates.json)に証明書を足し、[公開鍵の登録先](#公開鍵の登録先)に従って送り先を書く

署名を検証するサービスに公開鍵を登録します。
登録しないと、
その環境の署名付きコミットがそのサービスで未検証の扱いになります。
[公開鍵の配布](#公開鍵の配布)を行ってください。

### 公開鍵を作り直す時

副鍵の期限を延ばしたり入れ替えたりした公開鍵は、
環境の中で書き出し直します。
環境の中の鍵束に自分の主鍵の証明が入っていなければ、
書き出し直したものには証明が含まれません。
その場合は迎え入れる手順と同じく自分の主鍵で証明し直してください。

JSONを生成し直す時も、
必ず`--verify-with`に自分の公開鍵を渡してください。

登録先の公開鍵も更新します。
[公開鍵の配布](#公開鍵の配布)を行ってください。

### 公開鍵の登録先

公開鍵は、
メールアドレスから鍵を引くサーバには登録しません。
keys.openpgp.orgのようなサーバはメールアドレスひとつに鍵ひとつなので、
同じアドレスの鍵を登録すると、
アドレスで検索した時に暗号化に使えない環境の鍵が自分の鍵と入れ替わってしまうためです。

登録するのは、
コードホスティングのように、
その環境の署名を検証するサービスだけです。

[certificates.json](./certificates.json)の送り先に書いたところにしか配られないので、
メールアドレスから鍵を引くサーバを送り先に書かなければ、
そこへ送られることはありません。

## 他者の公開鍵

署名をよく検証する相手の公開鍵は、
このディレクトリに同梱して`home/core/gpg.nix`の`publicKeys`で全ての端末の鍵束へ取り込みます。

適用の時に取ってくるのではなく同梱するのは、
鍵の入れ替えや失効を差分としてレビューできて、
ネットワークに出られない環境でも適用できるためです。

`trust`は付けません。
理由は`home/core/gpg.nix`に書いています。
そのため署名は検証できますが、
鍵の有効性は不明のままで、
gitの`%G?`は`G`ではなく`U`になります。
有効と見なしたい鍵は、
[迎え入れる手順](#迎え入れる手順)と同じく自分の主鍵でユーザIDを証明してから同梱します。

同梱しない鍵は、
必要になった時に鍵サーバやWKDから取り込みます。
取り込んだ鍵に信用は付きません。

```zsh
gpg --locate-keys <メールアドレス>
gpg --recv-keys <フィンガープリント>
```

鍵サーバのkeys.openpgp.orgは、
持ち主がメールアドレスを確認していない鍵をユーザID抜きで返します。
gpgはユーザIDの無い鍵を取り込まないので、
そのような鍵は`--recv-keys`では取り込めません。
その時は配布元のファイルを直接取り込みます。

```zsh
curl --fail --location <配布元のURL> | gpg --import
```

### 同梱している鍵

- [github-web-flow-public-key.asc](./github-web-flow-public-key.asc):
  GitHubがWeb上のマージや編集で作るコミットに署名する鍵。
  配布元は<https://github.com/web-flow.gpg>。
  今の鍵と、期限の切れた前の鍵の2つの証明書が入っている。
  前の鍵は、それで署名された古いコミットを検証するために残している

### 足す時と更新する時

配布元から取り直した鍵を`key/<名前>-public-key.asc`に書き出して、
JSONを生成します。
配布元のファイルをそのまま置かずに一時的な鍵束を通して書き出すのは、
末尾の改行やヘッダのような形を、
このディレクトリの他の公開鍵と揃えるためです。

更新の時は、
既に同梱しているファイルも同じ鍵束へ先に取り込みます。
配布元が期限の切れた鍵を外していても、
古いコミットを検証するための鍵を残すためです。

取得と取り込みに失敗したら書き出しへ進みません。
`gpg --export`は鍵束が空でも成功するので、
そのまま進むと同梱しているファイルが空になるためです。

```zsh
name=<名前>
(
  set -o pipefail
  export GNUPGHOME=$(mktemp -d)
  asc=~/dotfiles/key/$name-public-key.asc
  if [ -e "$asc" ]; then gpg --import "$asc"; fi &&
    curl --fail --location <配布元のURL> | gpg --import &&
    gpg --export --armor > "$asc"
)
nix run ~/dotfiles#gpg-earendel -- json ~/dotfiles/key/$name-public-key.asc
```

JSONに出た主鍵のフィンガープリントを、
配布元が別の経路で公開しているものがあればそれと照合します。

```zsh
jq -r '.certificates[].primaryKey.fingerprint' ~/dotfiles/key/$name-public-key.json
```

GitHubはフィンガープリントを別の経路では公開していないので、
GitHubの上でマージして作られたコミットの署名を、
取り直したファイルだけを入れた鍵束で検証します。
`git verify-commit`は鍵束のどれか1つの鍵で検証できれば成功するので、
成功しただけでは余分な証明書が混ざっていないとは言えません。
証明書ごとにその鍵で署名されたコミットを並べて、
署名した主鍵の一覧がJSONの主鍵の一覧と一致することを確かめます。

```zsh
(
  export GNUPGHOME=$(mktemp -d)
  gpg --import ~/dotfiles/key/$name-public-key.asc
  diff \
    <(jq -r '.certificates[].primaryKey.fingerprint' ~/dotfiles/key/$name-public-key.json | sort) \
    <(for commit in <証明書ごとのコミット>; do
      git -C ~/dotfiles verify-commit --raw "$commit" 2>&1
    done | grep ' VALIDSIG ' | grep -o '[^ ]*$' | sort -u)
)
```

`diff`が何も出さなければ一致しています。
`VALIDSIG`の行の最後が、署名した主鍵のフィンガープリントです。
署名したコミットの見付からない証明書は、
GitHubのものだと確かめられないので同梱しません。

更新の時は、
JSONの差分が鍵の入れ替えや期限の変更として説明の付くものであることも確かめます。

新しく足す時は、
`home/core/gpg.nix`の`publicKeys`にも足します。
[certificates.json](./certificates.json)には足しません。
他者の鍵を配るのは持ち主の仕事です。

## 公開鍵の配布

公開鍵のファイルを更新した場合、
ネットワークサービスに載せている公開鍵の更新が必要です。

dotfilesが展開されている端末では公開鍵は自動で更新されるので更新不要です。

どの証明書をどのサービスへ配るかは[certificates.json](./certificates.json)に書いています。
dotfilesをマージして`./install.sh`を実行した後に、
以下を実行すると全ての証明書を全ての送り先へ配ります。

```zsh
nix run ~/dotfiles#gpg-earendel -- publish ~/dotfiles/key/certificates.json
```

`./install.sh`を先に実行するのは、
Keybaseが公開鍵をファイルからではなく普段の鍵束から読むためです。

何度実行しても構わないことや、
送り先ごとの詳しい動きは[gpg-earendelのREADME](../pkgs/gpg-earendel/README.md)に書いています。

### [GitHub](https://github.com/settings/keys)

`admin:gpg_key`の権限をGitHub CLIに与えてください。

```zsh
gh auth refresh --scopes admin:gpg_key
```

### [Keybase](https://keybase.io/)

`keybase`にログインしておいてください。

### [keys.openpgp.org](https://keys.openpgp.org/upload)

自分の主鍵の公開鍵だけを送ります。
独立した主鍵を持つ環境の公開鍵は、
[公開鍵の登録先](#公開鍵の登録先)の理由で送りません。

### [ncaq/ncaq.net: https://ncaq.net/](https://github.com/ncaq/ncaq.net)

ここだけは`publish`の対象外で、
手動で反映します。
放っておいても、
月に一度の依存の自動更新で反映されます。

dotfilesがマージされたあと、

```zsh
nix flake update --commit-lock-file \
  --option commit-lockfile-summary "build(deps): bump \`flake.lock\`"
```

を実行してPRを作って、
マージしてGitHub Actionsによるデプロイをトリガしてください。
