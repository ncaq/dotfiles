# コーディングエージェント用の一時作業ディレクトリを用意するモジュール。
# ディレクトリを作成して、
# そのパスを`codingAgentWorkDirFullPath`として他のモジュールへ渡します。
{
  config,
  osConfig ? null,
  ...
}:
let
  dirName = "coding-agent-work";
  # konokaプラグインは`${XDG_RUNTIME_DIR:-/tmp}/coding-agent-work/`を使用します。
  # この仕様は調査した上で変更する予定です。
  # どう変更するかの詳細はまだ決まっていません。
  codingAgentWorkDirFullPath =
    let
      uid = if osConfig != null then osConfig.users.users.${config.home.username}.uid else null;
      base = if uid != null then "/run/user/${toString uid}" else "/tmp";
    in
    "${base}/${dirName}/";
in
{
  _module.args = { inherit codingAgentWorkDirFullPath; };
  # 各スキルなどは最初にディレクトリを作りますが、念の為に事前に作っておきます。
  # `%t`はユーザのtmpfilesでは`$XDG_RUNTIME_DIR`に展開されます。
  # `$XDG_RUNTIME_DIR`はログアウトで消えるので、掃除の期間はデフォルトに任せます。
  # `/tmp`の方にフォールバックしても、
  # デフォルトではOSが10日で掃除するので大きな問題にはなりません。
  # `/tmp`を掃除しないOSはサポート外です。
  systemd.user.tmpfiles.rules = [
    "d %t/${dirName} 0700 - -"
  ];
}
