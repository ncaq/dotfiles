{ lib }:
let
  # 許可するライセンス。
  allowlistedLicenses = with lib.licenses; [
    nvidiaCudaRedist # 再配布可能ならまだマシ。
    unfreeRedistributable # 再配布可能ならまだマシ。
  ];
  # 明示的に許可するunfreeパッケージのリスト。
  allowedUnfreePackages = [
    "claude-code" # 一番使いやすいLLMエージェントのため仕方がない。
    "discord" # ネイティブ版の方が音声などが安定しているため仕方がない。
    "discord-unwrapped" # nixpkgs 26.11から`discord`は本体をこの名前で包んでいる。
    "open-webui" # 50人を超える場合のロゴなどの無変更要求だけで個人では自由に使える。
    "slack" # ネイティブ版の方が通知などが安定しているため仕方がない。
    "zoom" # ネイティブ版の方が動画などが安定しているため仕方がない。
  ];
  nixpkgsConfig = {
    inherit allowlistedLicenses;
    allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) allowedUnfreePackages;
  };
in
nixpkgsConfig
