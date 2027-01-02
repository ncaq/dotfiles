/**
  Home Assistantの自動化。

  画面で作ったものは`container.nix`の`automation ui`が別に読み込むので、ここに書いたものと並んで動く。
  ここに書いたものは画面では編集できないが、一時的に止めることはできる。

  SwitchBotの機器は`switchbot-fallback.nix`のまとめたエンティティで扱う。
  赤外線の照明とエアコンはクラウドの統合にしか無いので、そのエンティティを直に使う。
*/
{ importDirModules, ... }:
{
  imports = importDirModules ./.;
}
