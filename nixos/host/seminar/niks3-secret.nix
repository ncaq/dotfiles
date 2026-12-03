/**
  niks3のコンテナへAPIトークンと署名鍵を渡す定型を、
  `containers.<name>.local.niks3Secrets`の宣言から生成する。

  秘密情報はsops-nixで`secrets/<name>.yaml`の`api_token`と`sign_key`から、
  ホストの`<name>-api-token`と`<name>-sign-key`へ展開する。
  作り方はそれぞれのコンテナの定義に書いている。

  sops-nixの秘密情報はidmapped mountできないramfsにあるので、
  `local.idmapBindMounts`では渡せない。
  nspawnがホストのrootとして読んで、`--load-credential`でコンテナのPID 1のcredentialへ渡す。
  そのため秘密情報の所有者は既定のrootのままにする。

  コンテナのPID 1のcredentialはrootしか読めないので、
  使うユニットごとに`LoadCredential`でniks3のユーザが読めるcredentialへ複製して、
  `/run/<name>/`の下へ読み取り専用でbindし、そのパスをモジュールへ渡す。
  GCもAPIトークンでサーバへ繋ぐので、`niks3-gc`にもAPIトークンを渡す。
  署名はサーバだけがする。
*/
{ lib, config, ... }:
let
  # ユニットごとに使う秘密情報。
  # 名前はsopsの秘密情報の接尾辞、コンテナのcredential、bindする先のファイル名を兼ねる。
  unitSecrets = {
    niks3 = [
      "api-token"
      "sign-key"
    ];
    niks3-gc = [ "api-token" ];
  };
  # sopsのファイルの中のキー。
  secretKeys = {
    api-token = "api_token";
    sign-key = "sign_key";
  };
  hostSecrets = config.sops.secrets;
  clients = lib.attrNames (lib.filterAttrs (_: c: c.local.niks3Secrets) config.containers);
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        let
          pathOf = secret: "/run/${name}/${secret}";
        in
        {
          options.local.niks3Secrets = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "niks3のAPIトークンと署名鍵を、sops-nixからコンテナのniks3へ渡すか。";
          };

          config = lib.mkIf config.local.niks3Secrets {
            extraFlags = lib.mapAttrsToList (
              secret: _: "--load-credential=${secret}:${hostSecrets."${name}-${secret}".path}"
            ) secretKeys;
            config = {
              services.niks3 = {
                apiTokenFile = pathOf "api-token";
                signKeyFiles = [ (pathOf "sign-key") ];
              };
              systemd.services = lib.mapAttrs (_: secrets: {
                serviceConfig = {
                  LoadCredential = map (secret: "${secret}:/run/credentials/@system/${secret}") secrets;
                  BindReadOnlyPaths = map (secret: "%d/${secret}:${pathOf secret}") secrets;
                };
              }) unitSecrets;
            };
          };
        }
      )
    );
  };

  config = {
    sops.secrets = lib.mkMerge (
      map (
        name:
        lib.mapAttrs' (
          secret: key:
          lib.nameValuePair "${name}-${secret}" {
            sopsFile = ../../../secrets + "/${name}.yaml";
            inherit key;
            restartUnits = [ "container@${name}.service" ];
          }
        ) secretKeys
      ) clients
    );

    systemd.services = lib.listToAttrs (
      map (
        name:
        lib.nameValuePair "container@${name}" {
          requires = [ "sops-install-secrets.service" ];
          after = [ "sops-install-secrets.service" ];
        }
      ) clients
    );
  };
}
