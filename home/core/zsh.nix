{
  lib,
  config,
  ...
}:
let
  zshDotDir = config.programs.zsh.dotDir;
  zshUserDotDir = "${zshDotDir}/.zsh.d";
in
{
  programs = {
    zsh = {
      enable = true;

      # 対話的なシェルではtmuxを起動して、Nixの自動生成するものではないユーザのzshrcを読み込む。
      initContent = ''
        if [[ -x "$(command -v ${lib.getExe config.programs.tmux.package})" ]] \
          && [[ -z "$TMUX" ]] && [[ $- == *i* ]]; then
          if ${lib.getExe config.programs.tmux.package} new -A -s master; then
            exit
          else
            echo "Warning: tmux failed to start. Falling back to normal shell." >&2
          fi
        fi
        # tmuxの中のシェルと、tmuxを起動しなかったか起動に失敗したシェルで読み込みます。
        if [ -f "${zshUserDotDir}/.zshrc" ]; then
          source "${zshUserDotDir}/.zshrc"
        fi
      '';
    };

    autojump.enable = true;

    git-repo-subscribe.repositories.dot-zsh = {
      url = "https://github.com/ncaq/.zsh.d.git";
      path = zshUserDotDir;
    };
  };

  home.shell.enableZshIntegration = true;
}
