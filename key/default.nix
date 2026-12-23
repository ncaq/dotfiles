/**
  自分の証明書の識別子。

  どの副鍵を使うかは、ここでは決めない。
  副鍵は環境ごとに持っているものが違い得るので、
  署名の副鍵は`holder-module.nix`の`local.keyHolder.signerFor`でメールアドレスから選び、
  SSH認証などの副鍵は`local.keyHolder.keys`から能力で選ぶ。
*/
let
  inherit (builtins.fromJSON (builtins.readFile ./ncaq-public-key.json)) certificates;

  # このファイルは1つの証明書の識別子を並べるので、
  # 書き出しに複数の証明書が入っていたらどれを指すか決められない。
  certificate =
    if builtins.length certificates == 1 then
      builtins.head certificates
    else
      throw "ncaq-public-key.jsonの証明書が1つではありません: ${toString (builtins.length certificates)}個";
in
{
  inherit (certificate.primaryKey) fingerprint;

  primaryKeyId = certificate.primaryKey.keyId;

  publicKeyFile = ./ncaq-public-key.asc;
}
