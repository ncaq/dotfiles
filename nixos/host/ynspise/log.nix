/**
  journalをseminarの受け手のソケットへ送る。

  他のコンテナへ`nixos/container/log.nix`が入れているものと同じ設定。
  seminarからは`machine-log ynspise`で読める。

  パスは`nixos/isolate/journal-forward.nix`の`containerSocket`と同じ値。
  このホストは`nixos/isolate/`を読み込まないので、そこから引けない。
*/
{
  services.journald.settings.Journal.ForwardToSocket = "/run/machine-log/socket";
}
