/**
  journalをseminarの受け手のソケットへ送る。

  送り方と理由は`nixos/isolate/journal-forward.nix`に書いている。
  他のコンテナには`nixos/container/log.nix`が同じ設定を入れているが、
  構成をホストの外に持つこのコンテナには入らないので、ここに書く。
  seminarからは`machine-log ynspise`で読める。

  パスは`nixos/isolate/journal-forward.nix`の`containerSocket`と同じ値。
  このホストは`nixos/isolate/`を読み込まないので、そこから引けない。
  食い違っていないかは`nixos/host/seminar/ynspise.nix`が確かめる。
*/
{
  services.journald.settings.Journal.ForwardToSocket = "/run/machine-log/socket";
}
