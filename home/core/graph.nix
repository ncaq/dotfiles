{ pkgs, ... }:
{
  home.packages = with pkgs; [
    graphviz
    # `docs/network.md`のようなMermaidの図を手元で描画して確かめます。
    mermaid-cli
    plantuml
  ];
}
