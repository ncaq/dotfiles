rec {
  # 公開鍵のフィンガープリント。
  fingerprint = "7DDE3BC405DC58D94BF661D342248C7D0FB73D57";

  # 主鍵の鍵ID。
  # OpenPGP v4の鍵IDはフィンガープリントの下位64ビットなので、末尾の16桁を切り出します。
  primaryKeyId = builtins.substring 24 16 fingerprint;

  # 署名と認証機能のある副鍵の鍵ID。
  identityKey = "ACA66AB679E75544";

  # 公開鍵ファイルのパス。
  publicKeyFile = ./ncaq-public-key.asc;

  # SSH認証に使用するGPGサブキーのkeygrip。
  # `gpg --list-keys --with-keygrip`で[A]能力を持つサブキーのkeygripを確認できます。
  sshKeygrip = "29C212A380A9E2977752FA41C35A2F9BF6CA24E2"; # 認証サブキー 0xACA66AB679E75544
}
