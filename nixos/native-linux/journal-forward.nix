/**
  コンテナとmicroVMの中のjournalを、
  構造化されたフィールドを保ったままホストへ送る仕組みのうち、
  ゲストとホストの両方が使う値を`journalForward`として他のモジュールへ渡す。

  ゲストの設定へ入れるのは、コンテナへは`machine-log.nix`が、
  microVMへは`nixos/host/seminar/microvm-log.nix`が行う。
  ホストで受けるのは`machine-log.nix`で、読み方もそちらに書いている。

  コンテナは`ephemeral`でmicroVMのルートはtmpfsなので、
  中のjournalは止めた時に消える。
  microVMにはsshdも無く、動いている間に中へ入って読むこともできない。
  障害が起きても原因を追えないまま再起動することになるので、
  中のjournalをホストへ送って残す。

  # 送り方

  ゲストのjournaldの`ForwardToSocket=`で、
  全てのエントリをJournal Export Formatでホストのソケットへ送る。
  ホストではマシンごとの`systemd-journal-remote`が受けて、
  マシンごとのディレクトリへjournalのファイルとして書く。
  ユニット名や優先度などのフィールドが残るので、
  `machine-log forgejo _SYSTEMD_UNIT=forgejo.service`のように絞り込める。

  - コンテナ: ホストの`/run/machine-log/<名前>/socket`を、
    コンテナの`/run/machine-log/socket`として見せる
  - microVM: vsockでホスト(CID 2)の`vsockPort`へ送る。
    cloud-hypervisorはこれを、
    VMの作業ディレクトリの`notify.vsock_<ポート>`というUNIXソケットへの接続にする

  以前はゲストのjournaldをコンソールへ書かせていたが、
  ホストではコンソールの1行として入るのでフィールドが全て失われていた。

  # 他の方法を採らない理由

  ゲストのjournalのディレクトリをホストと共有して、
  ホストの`journalctl`で読む方法は採らない。
  journalのファイルは内部にオフセットを多く持つバイナリの形式で、
  ゲストのrootが書いたファイルをホストで解析することになる。
  CIのランナのmicroVMは持ち込まれたコードがrootで動く前提で隔離しているので、
  ここを攻撃面にしたくない。
  コンテナでは、nspawnが`ephemeral`のコンテナのjournalをホストへリンクしないので、
  そもそも使えない。

  `ForwardToSocket=`ならホストが解析するのはJournal Export Formatのストリームで、
  受けるのは`systemd-journal-remote`の中の、ファイルのjournalとは別のパーサになる。
  受け手はマシンごとに専用ユーザでネットワークを持たずに動かして、
  ホストへ書けるのは自分のログのディレクトリだけにしている。

  # 信頼できるのはどこで受けたかだけ

  `systemd-journal-remote`は受け取ったフィールドを書き換えずにそのまま書く。
  `_SYSTEMD_UNIT`や`_HOSTNAME`や`_PID`のような、
  ゲストの中ではjournaldが付けて改竄できないフィールドも、
  ゲストのrootなら好きな値で送れる。
  絞り込みには使えるが、どのマシンのログかの根拠になるのは、
  どのソケットで受けてどのディレクトリへ書いたかだけになる。
  マシンごとに受け手を分けているのはこのため。

  # 取りこぼし

  journaldはソケットへブロッキングで同期的に書く。
  ホストの受け手が止まるとゲストのjournaldも止まる。
  書けなかったら接続を閉じて、次のエントリで接続し直すが、送り直しはしない。
  受け手が起動し直している間のログと、
  microVMでvsockのドライバが使えるようになる前のログは失われる。
*/
{
  _module.args.journalForward = {
    # microVMのゲストが送る先のvsockのポート。
    # `systemd-journal-remote`の既定のTCPのポートに合わせているが、vsockなので意味は無い。
    # microvm.nixが起動の通知に使う8888とは別にしておけば良い。
    vsockPort = 19532;

    # ゲストのjournaldに、全てのエントリを`address`へ送らせる。
    # `address`の書式は`journald.conf(5)`の`ForwardToSocket=`のもの。
    guestModule = address: {
      services.journald.extraConfig = ''
        ForwardToSocket=${address}
      '';
    };
  };
}
