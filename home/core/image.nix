{ pkgs, ... }:
{
  home.packages = with pkgs; [
    imagemagick
    libavif
    librsvg # SVGをPNGなどに変換する`rsvg-convert`を含みます。
    libwebp
    mozjpeg
    oxipng
  ];
}
