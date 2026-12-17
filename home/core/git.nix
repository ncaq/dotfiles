{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:
let
  email = "ncaq@ncaq.net";

  # コミットに書くメールアドレスに紐付く鍵のうち、作成日時が最も新しいものを選ぶ。
  # 選び方は`key/mk-holders.nix`の`signerFor`に書いている。
  # 該当する鍵を持っていない環境では、署名の設定を何も書かない。
  # 署名を既定にしたままだとコミットのたびに鍵が見つからずに失敗するので。
  # 署名しないと明示もしないのは、
  # GitHub Codespacesのように環境が自前の署名の仕組みをシステムの設定で用意している時に、
  # ユーザの設定で打ち消さないため。
  signer = config.local.keyHolder.signerFor email;
in
{
  imports = [ inputs.git-hooks.modules.homeManager.default ];
  programs = {
    git = {
      enable = true;
      lfs.enable = true;
      # home-managerは`null`の項目に対応する設定を書かない。
      # `format`も`gpg.openpgp.program`を書いてシステムの`gpg.program`より優先させるので`null`にする。
      signing =
        if signer == null then
          {
            format = null;
            key = null;
            signByDefault = null;
          }
        else
          {
            format = "openpgp";
            # 末尾の`!`でgpgに他の副鍵を選ばせず、この鍵で署名させる。
            key = "${signer.key.fingerprint}!";
            signByDefault = true;
          };
      settings = {
        user = {
          name = "ncaq";
          inherit email;
        };
        color.ui = true;
        core = {
          autocrlf = false;
          editor = "emacsclient --reuse-frame --alternate-editor=emacs";
          quotePath = false;
          symlinks = true;
        };
        diff.algorithm = "histogram";
        fetch.prune = true;
        init.defaultBranch = "master";
        log.date = "iso";
        pager = {
          diff = "bat";
          log = "bat";
          show = "bat";
        };
        pull = {
          prune = true;
          rebase = false;
        };
        push.default = "current";
        rerere.enabled = true;
        github.user = "ncaq";
        # passのトークンは暗号鍵が無いと復号できないので、
        # トークンを入れる`pass.nix`と同じ条件で紐付けます。
        credential."https://forgejo.ncaq.net" = lib.mkIf config.local.keyHolder.capabilities.encrypt {
          helper = "!${pkgs.pass-git-helper}/bin/pass-git-helper $@";
          useHttpPath = false;
          username = "ncaq";
        };
        # Git LFSのロック機能は基本的に使わないので、
        # ユーザグローバルではpushのたびの検証と通知を無効化します。
        lfs = {
          "https://github.com/".locksverify = false;
          "https://forgejo.ncaq.net/".locksverify = false;
        };
      };
      ignores = [
        "**/.claude/scheduled_tasks.lock"
        "**/.claude/settings.local.json"
        ".DS_Store"
        "Thumbs.db"
      ];
    };
    git-hooks.enable = true;

    gh.enable = true;
  };
  home.packages = with pkgs; [ zizmor ];
}
