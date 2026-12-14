{
  lib,
  pkgs-unstable,
  config,
  codingAgentDeniedCommands,
  codingAgentWorkDirFullPath,
  isSmallStorage,
  ...
}:
{
  programs.opencode = {
    # 大きいので、ストレージの小さい環境では入れません。
    enable = !isSmallStorage;
    # コーディングエージェントは更新が早くサーバも最新バージョンを要求しがちなのでunstableを使います。
    package = pkgs-unstable.opencode;
    # グローバル指示です。
    # `~/.config/opencode/AGENTS.md`に配置されます。
    context = config.prompt.codingAgent;
    # `mcp.nix`と連携します。
    enableMcpIntegration = true;
    # `~/.config/opencode/opencode.json`に配置されます。
    settings = {
      # パッケージはNixで管理しているため自己アップデートは無効にします。
      autoupdate = false;
      model = "github-copilot/gpt-6.1-sol";
      small_model = "github-copilot/gpt-6-luna";
      lsp = true;
      # Ollamaのproviderは`opencode-ollama.nix`が登録します。
      permission = {
        external_directory = {
          # Claude Codeと同じ追加ディレクトリを許可します。
          "${codingAgentWorkDirFullPath}**" = "allow";
          "/nix/store/**" = "allow";
          "~/dotfiles/**" = "allow";
        };
        # Claude Codeのdenyと揃えたコマンドを拒否します。
        # 最後に一致した規則が勝ち、どれにも一致しないと`ask`になるので、
        # 他のコマンドを許可する`*`を先に置きます。
        # JSONのキーは辞書順に並ぶので`*`が他の規則より先に出ます。
        bash = {
          "*" = "allow";
        }
        // builtins.listToAttrs (
          map (command: lib.nameValuePair "${command} *" "deny") codingAgentDeniedCommands
        );
      };
    };
    # キーの名前を間違えても黙って無視されないように、
    # パッケージが同梱するJSON Schemaでビルド時に確かめます。
    validateFiles.cli = true;
    # `home/linked/.claude/keybindings.json`と共通の操作へ寄せます。
    # `~/.config/opencode/cli.json`に配置されます。
    cli.keybinds = {
      "prompt.editor" = "ctrl+l";
      "session.undo" = "ctrl+/";
      "session.interrupt" = "ctrl+g";
      "input.submit" = "meta+return";
      "input.newline" = "return";
      "prompt.history.previous" = "up,ctrl+t";
      "prompt.history.next" = "down,ctrl+n";
      "dialog.select.prev" = "up,ctrl+t";
      "dialog.select.next" = "down,ctrl+n";
      "dialog.select.submit" = "meta+return";
      "prompt.autocomplete.prev" = "up,ctrl+t";
      "prompt.autocomplete.next" = "down,ctrl+n";
      "prompt.autocomplete.hide" = "ctrl+g";
      "prompt.autocomplete.select" = "meta+return";
      # tmuxのスクロールキーと同じ操作でメッセージをスクロールできるようにします。
      # tmuxはalternate screen上のペインではこれらのキーをアプリに透過してくるので、
      # OpenCode側で同じ挙動を割り当てて通常のターミナルとスクロール操作を揃えます。
      "session.line.up" = "shift+up";
      "session.line.down" = "shift+down";
      "session.page.up" = "pageup,shift+left";
      "session.page.down" = "pagedown,shift+right";
      # shift+矢印のデフォルトは入力欄のテキスト選択ですが、
      # スクロールキーとして使うため無効化します。
      "input.select.up" = "none";
      "input.select.down" = "none";
      "input.select.left" = "none";
      "input.select.right" = "none";
    };
  };
}
