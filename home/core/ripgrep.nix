{
  programs = {
    ripgrep = {
      enable = true;
      arguments = [
        "--smart-case"
        # gzipやxzなどで圧縮したファイルも展開して検索します。
        # zipやjarのようなアーカイブは対象外です。
        "--search-zip"
        "--line-number"
        "--type-not=svg" # SVGはXMLなのでテキスト検索してしまいますが膨大な結果が返って来るので除外。
        "--hidden" # 隠しファイルも検索します。`.gitignore`に書かれたものは除外されたままです。
        "--glob=!.git" # hiddenを有効にすると`.git`も対象になってしまうので避けます。
        "--sort=path" # ソート順を安定させます。
      ];
    };
    ripgrep-all = {
      enable = true;
    };
  };
}
