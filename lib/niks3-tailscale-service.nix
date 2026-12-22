/**
  niks3のTailscale Service名を、インスタンスの名前から組み立てる関数。

  型: String -> String

  インスタンスは`niks3-public`と`niks3-private`で、
  定義は`nixos/host/seminar/niks3.nix`にある。

  公開する側のseminarと、
  substituterやアップロード先として接続する側の両方が同じ名前を必要とする。
  それぞれにリテラルで書くと、
  名前を変えたときに片方が静かに古いままになる。
  接続先が落ちている場合と区別が付かず、
  接続がタイムアウトするまで気付けないため、
  規則は1箇所に集める。

  公開するのは常時起動のseminarだけなので、
  `lib/ollama-tailscale-service.nix`のように公開するマシンのホスト名をService名に入れることはしない。

  ホスト名の形は`lib/niks3-tailscale-host.nix`が、
  URLの形は`lib/niks3-tailscale-url.nix`が持っている。

  ```nix
  service = localLib.niks3TailscaleService "niks3-private";
  ```
*/
name: "svc:${name}"
