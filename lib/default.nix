/**
  `lib/`の定義を1つの属性集合にまとめたもの。

  型: { lib, inputs } -> AttrSet

  `flake.nix`が1回だけ組み立てて、`localLib`という名前で`lib/`の外へ配る。
  `lib/`の中のファイル同士は相対パスで`import`する。

  NixOS Testの中のマシンは別のモジュール評価なので、`localLib`は届かない。
  `nixos/core/caddy.test.nix`のように、
  テストが受け取った`localLib`から、
  マシンのモジュールが必要とする引数(`hardening`など)を`node.specialArgs`へ自分で渡す。

  # `lib/`に置くもの

  `lib/`はなるべく小さく保つ。
  置くのは以下のどれかに当てはまるものだけにする。

  - 引数を取って値を返す関数で、特定のモジュールの都合に依らないもの。
    `fetch-hugging-face.nix`や`parse-ipv6.nix`のように、性質がライブラリそのものであるもの
  - NixOSとhome-managerと`pkgs/`のように、複数の木から共有される定義。
    `tailnet.nix`のように、NixOSの`config`を読めない構成からも同じ値を引く必要があるもの
  - `import-dir-modules.nix`のように、`flake.nix`が構成を組み立てる土台になるもの

  当てはまらないものは、使う側の近くに置く。

  - 使う場所が1つのファイルに閉じていて短いものは、そのファイルに直接書く
  - 長いものや、複数のモジュールから等しく使われるものは、使う側のディレクトリに独立したファイルとして置く。
    置くだけで読み込まれるディレクトリではモジュールにして、
    `nixos/client/seminar-cifs.nix`のように`_module.args`で渡すか、
    `nixos/core/cpu-target-kernel.nix`のように自分で設定する
  - パッケージと組になるモジュールや関数は、`pkgs/<名前>/`の隣に置く(`pkgs/README.md`)
  - ホストをまたいで共有する値は、`flake.nix`の`hostInfo`に書く

  # 引数

  - `inputs`: flakeの`inputs`。`localPackagesOverlay`がnixpkgsに無いパッケージを取るのに使う
*/
{ lib, inputs }:
let
  # ファイルごとに引数の形が違うので、ディレクトリを走査せずに明示的に並べる。
  # ファイルを足したらここにも1行足す。
  localLib = {
    containerDefinitions = import ./container-definitions.nix { inherit lib; };
    cpuOptimizedOverlay = import ./cpu-optimized-overlay.nix;
    cpuTargets = import ./cpu-targets.nix { inherit lib; };
    duplicates = import ./duplicates.nix { inherit lib; };
    fetchHuggingFace = pkgs: import ./fetch-hugging-face.nix { inherit pkgs; };
    gpuSpecs = import ./gpu-specs.nix { inherit lib; };
    hardening = import ./systemd-hardening.nix;
    importDirModules = import ./import-dir-modules.nix { inherit lib; };
    ipv6AddressType = import ./ipv6-address-type.nix { inherit lib; };
    localPackagesOverlay = import ./local-packages-overlay.nix { inherit lib inputs localLib; };
    nftablesRules = import ./nftables-rules.nix { inherit lib; };
    niks3TailscaleHost = import ./niks3-tailscale-host.nix { inherit lib; };
    niks3TailscaleService = import ./niks3-tailscale-service.nix;
    niks3TailscaleUrl = import ./niks3-tailscale-url.nix { inherit lib; };
    nixCaches = import ./nix-caches.nix { inherit lib; };
    nixosTestScript = import ./nixos-test-script.nix { inherit lib; };
    nixpkgsConfig = import ./nixpkgs-config.nix { inherit lib; };
    nspawnIfname = import ./nspawn-ifname.nix { inherit lib; };
    ollamaContext = import ./ollama-context.nix { inherit lib; };
    ollamaModelNames = import ./ollama-model-names.nix;
    ollamaTailscaleService = import ./ollama-tailscale-service.nix;
    ollamaTailscaleUrl = import ./ollama-tailscale-url.nix { inherit lib; };
    parseIpv6 = import ./parse-ipv6.nix { inherit lib; };
    plamoTranslateModel = pkgs: import ./plamo-translate-model.nix { inherit pkgs; };
    pythonRequirements = import ./python-requirements.nix { inherit lib; };
    tailnet = import ./tailnet.nix;
  };
in
localLib
