# MuseのVMで入れない大きなパッケージ。
#
# ストアは永続するホームディレクトリに置くので、容量を食うものは外します。
# どれもクロージャの中で他と共有していない分が大きいものです。
{
  local.omitPackages = [
    # SwiftのツールチェインをSwiftのLanguage Serverのためだけに持ち込みます。
    "sourcekit-lsp"
    # GHCと合わせて数GiBになります。
    "haskell-language-server"
    # 整形のためにrustfmtを通してRustのツールチェインを持ち込みます。
    "prettybat"
  ];
}
