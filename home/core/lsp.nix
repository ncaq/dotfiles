{
  config,
  lib,
  pkgs,
  ...
}:
{
  # 様々なツールで利用するlspサーバをインストールします。
  # Emacsなどのテキストエディタや、
  # コーディングエージェントなどが利用します。
  home.packages = lib.filter (package: !lib.elem (lib.getName package) config.local.omitPackages) (
    with pkgs;
    [
      astro-language-server
      bash-language-server # Bashなどのシェルスクリプト
      biome # JavaScriptやTypeScriptなどのWeb言語
      ccls # CとC++
      clang-tools # CとC++向けのclangdを含みます
      clojure-lsp
      cmake-language-server
      csharp-ls
      dart # Dart SDK内蔵のLanguage Server
      dhall-lsp-server
      docker-compose-language-service
      dockerfile-language-server
      elixir-ls
      elmPackages.elm-language-server
      erlang-language-platform
      fortls # Fortran
      fsautocomplete # F#
      gleam # Gleam内蔵のLanguage Server
      gopls # Go
      graphql-language-service-cli
      haskell-language-server
      jdt-language-server # Java
      kotlin-language-server
      ltex-ls-plus # LaTeXやMarkdownなどの文法・スペル検査
      lua-language-server
      marksman # Markdown
      metals # Scala
      nginx-language-server
      nil # Nix
      nixd # Nix、評価や補完機能が豊富な実装
      ocamlPackages.ocaml-lsp
      oxlint # JavaScriptやTypeScript向けの高速LSPとlinter
      prisma_7 # Prisma CLI内蔵のLanguage Server
      pyright # Pythonの型検査と補完
      ruby-lsp
      serve-d # D
      sourcekit-lsp # SwiftとObjective-C
      sqls # SQL
      svelte-language-server
      tailwindcss-language-server
      taplo # TOML
      terraform-ls
      texlab # LaTeX
      tinymist # Typst
      ty # Python向けの高速な型検査と補完
      typescript-language-server # TypeScriptとJavaScript
      vscode-langservers-extracted # HTML、CSS、JSON、ESLint
      vue-language-server
      yaml-language-server
      zls # Zig
    ]
  );
}
