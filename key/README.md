# GPG鍵の運用方法

## 前提知識

鍵のフィンガープリントや鍵IDやkeygripは、
[ncaq-public-key.asc](./ncaq-public-key.asc)から`gpg-earendel`で生成した
[ncaq-public-key.json](./ncaq-public-key.json)を唯一の情報源にしています。
Nixのモジュールも以下の手順も、
値を書き写さずにJSONから読みます。

以下の手順では主鍵のフィンガープリントを`fingerprint`という変数に入れておきます。

```zsh
fingerprint=$(jq -r '.certificates[0].primaryKey.fingerprint' ~/dotfiles/key/ncaq-public-key.json)
```

## 秘密鍵の隔離(gpg-vault)

NixOSホストでは秘密鍵ファイルの実体を通常ユーザから隔離しています。
コーディングエージェントなどが通常ユーザ権限でディレクトリを一括アップロードしても、
秘密鍵ファイル自体は流出しないようにするための「うっかり防止」です。

通常ユーザのgpgとsshはソケット経由でvaultのagentを使うため、
署名と復号とSSH認証の使い勝手は通常とほぼ同じです。
秘密鍵のエクスポートやインポートのような管理の操作は通常ユーザからはできず、
gpg-vaultユーザとして行います。

仕組みと使い方は[pkgs/gpg-vault/README.md](../pkgs/gpg-vault/README.md)に書いています。
以下の手順のうちNixOSホストで秘密鍵を管理する操作は、
そこに書いている通りgpg-vaultユーザとして実行します。

## 鍵の構成

- 暗号副鍵: 全端末で共通
- 署名副鍵: 全端末で共通(認証機能も付与)

どの環境がどの鍵の秘密鍵を持っているかは`holders.json`に書いています。
モジュールからは`holder-module.nix`の`local.keyHolder`オプションで読みます。
`holders.nix`はそのオプションの中身を組み立てるもので、モジュールから直接は読みません。
副鍵を配ったり失効させたりした時は`holders.json`も更新してください。
sshを受け入れるholderは`nixos/core/ssh.nix`の`acceptedHolders`で名前を並べているので、
新しいholderからsshを受け入れる時はそちらにも足してください。

### 全副鍵を共通にしている理由

#### 暗号鍵

データを送る側からするとどの暗号鍵に向けて暗号化すれば良いか分からなくなるため、
普通の個人運用ではほぼメリットがありません。

#### 署名鍵

端末ごとに分けると管理が煩雑になります。

どうせ漏れたら全ての副鍵を失効させた方が安全なため、
あまり分けるメリットがありません。

実用上のメリットより運用コストが上回ります。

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

新しい端末に副鍵を配布する場合は、
まず[holders.json](./holders.json)にその端末のholderを足して、
配る鍵のフィンガープリントを書きます。
その上で通常は以下の手段を使います。

```zsh
holder=<新しい端末のholderの名前>
(
  umask 077
  sudo -u gpg-vault env GNUPGHOME=/var/lib/gpg-vault/.gnupg \
    gpg --export-secret-subkeys --armor \
    $(jq -r --arg holder "$holder" '.holders[$holder].keys[] + "!"' ~/dotfiles/key/holders.json) \
    > subkeys-secret.asc
)
```

などで安全な場所に副鍵のシークレットキーをエクスポートします。
通常ユーザのgpgからのエクスポートはvaultのagentが拒否します。

主鍵をインポートする必要はありません。

`holders.json`に書いた鍵だけを書き出すので、
書き出したものと`holders.json`が食い違いません。
末尾の`!`はその副鍵だけを指定するためのものです。

自分の所有するローカルのUSBメモリを繋いで転送します。
転送後USBメモリからは鍵を削除します。

USBメモリを使えない場面はまだ遭遇していませんが、
ネットワークと一時的な公開鍵暗号システムを使って転送する方法が考えられます。
その場面に遭遇したら追記します。

## 副鍵の更新手順

副鍵の有効期限が近づいた場合や、
新しい副鍵に更新する場合の手順です。

### 副鍵生成

主鍵が保存されているUSBメモリをマウントし、
`GNUPGHOME`を設定。

```zsh
export GNUPGHOME=/mnt/<USBメモリ>/.gnupg
gpgconf --kill gpg-agent
```

署名・認証副鍵を追加。

```zsh
gpg --quick-add-key "$fingerprint" ed25519 sign,auth 5y
```

鍵一覧を見て発行された副鍵を確認。
普通は末尾に追加されています。
副鍵のフィンガープリントをメモしておきます。

```zsh
gpg --list-keys --with-subkey-fingerprint --full-timestrings "$fingerprint"
```

副鍵をエクスポート。
暗号副鍵と署名認証副鍵の両方を含めます。

```zsh
gpg --export-secret-subkeys \
  --armor <暗号副鍵のフィンガープリント>! <署名認証副鍵のフィンガープリント>! > \
  subkeys-secret.asc
```

公開鍵をエクスポート。

```zsh
gpg --export --armor "$fingerprint" > ~/dotfiles/key/ncaq-public-key.asc
```

`GNUPGHOME`を元に戻してUSBメモリをアンマウント。

```zsh
unset GNUPGHOME
gpgconf --kill gpg-agent
```

### 端末にimport

副鍵をimportします。
通常ユーザのgpgからの秘密鍵のimportはvaultのagentが拒否するので、
gpg-vaultユーザとして実行します。
秘密鍵は`/var/lib/gpg-vault/.gnupg/private-keys-v1.d/`に保存されます。
gpg-vaultユーザからファイルが読めなくても良いように、
標準入力で渡します。

```zsh
sudo -u gpg-vault env GNUPGHOME=/var/lib/gpg-vault/.gnupg \
  gpg --pinentry-mode loopback --import < subkeys-secret.asc
```

パスフレーズを削除します。
vaultのagentはgpg-vaultユーザで動いており、
pinentryがユーザ境界を跨いで端末を開けないため、
loopbackモードでgpg自身にパスフレーズを入力します。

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

[ncaq-public-key.asc](./ncaq-public-key.asc)を更新したら、
そこからJSONを生成し直します。

```zsh
nix run ~/dotfiles#gpg-earendel -- json ~/dotfiles/key/ncaq-public-key.asc
```

[holders.json](./holders.json)の各holderの鍵を、
配った副鍵のフィンガープリントに書き換えます。
失効させた副鍵は消し忘れても持っていないものとして扱われますが、
読みやすさのために消しておきます。

gitやメールの署名に使う副鍵はholderが持っている鍵とメールアドレスから、
SSH認証に使う副鍵はholderが持っている鍵の能力から自動で選ばれるので、
他に書き換えるところはありません。
コミットしてPRを作ってマージしてください。

その後`./install.sh`を実行して、
端末の鍵を更新してください。

## 公開鍵の更新先

[ncaq-public-key.asc](./ncaq-public-key.asc)
を更新した場合、
公開鍵の更新が必要です。

dotfilesが展開されている端末では公開鍵は自動で更新されるので更新不要です。

以下のネットワークサービスには手動反映が必要です。

### [GitHub](https://github.com/settings/keys)

十分な権限をGitHub CLIに与えてください。
できない場合はWeb UIで手動更新してください。

```zsh
gh gpg-key list
gh gpg-key delete "$(jq -r '.certificates[0].primaryKey.keyId' ~/dotfiles/key/ncaq-public-key.json)" --yes
gh gpg-key add ~/dotfiles/key/ncaq-public-key.asc --title ncaq-public-key.asc
```

### [Keybase](https://keybase.io/)

```zsh
keybase pgp update
```

### [keys.openpgp.org](https://keys.openpgp.org/upload)

```zsh
gpg --keyserver keys.openpgp.org --send-keys "$fingerprint"
```

### [ncaq/ncaq.net: https://ncaq.net/](https://github.com/ncaq/ncaq.net)

dotfilesがマージされたあと、

```zsh
nix flake update --commit-lock-file \
  --option commit-lockfile-summary "build(deps): bump \`flake.lock\`"
```

を実行してPRを作って、
マージしてGitHub Actionsによるデプロイをトリガしてください。
