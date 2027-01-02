# 文書をテキストとして読むためのパッケージ。
{ pkgs, ... }:
{
  home.packages = with pkgs; [
    html2text
    poppler-utils # PDFからテキストを取り出す`pdftotext`などを含みます。
    tesseract # 画像の中の文字を読み取るOCR。
  ];
}
