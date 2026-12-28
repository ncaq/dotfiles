# Home Assistantが起動する前に、`.storage`の状態のファイルの一部だけを書き換えるコマンド。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  inherit (config.containers.hass.config.services.home-assistant) configDir;
  inherit (config.local.homeAssistant) updateStorage;
in
{
  options.local.homeAssistant.updateExistingStorage = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    default = pkgs.writeShellApplication {
      name = "home-assistant-update-existing-storage";
      runtimeInputs = [ pkgs.jq ];
      text = ''
        file=${lib.escapeShellArg configDir}/.storage/$1
        if [[ -e $file ]] && jq --exit-status '.data | type == "object"' "$file" >/dev/null; then
          ${lib.getExe updateStorage} "$@"
        fi
      '';
    };
    defaultText = lib.literalMD "既にある状態のファイルだけを`jq`で書き換えるコマンド";
    description = ''
      引数は`updateStorage`と同じで、ファイルが無いか壊れている時は何もしないコマンド。
      統合やエンティティの一覧のように、`data`が空だとHome Assistantが読み込めないファイルに使う。
    '';
  };

  options.local.homeAssistant.updateStorage = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    default = pkgs.writeShellApplication {
      name = "home-assistant-update-storage";
      runtimeInputs = with pkgs; [
        coreutils
        jq
      ];
      text = ''
        key=$1
        shift
        mkdir -p ${lib.escapeShellArg configDir}/.storage
        cd ${lib.escapeShellArg configDir}/.storage
        # Home Assistantは、壊れたファイルを改名して既定値で起動を続ける。
        # ここで失敗するとその回復に辿り着けないので、同じように退避して作り直す。
        # 空のファイルでは`jq`が何も出力しないので、これも壊れているものとして扱われる。
        if ! jq --exit-status '.data | type == "object"' "$key" >/dev/null; then
          if [[ -e $key ]]; then
            mv "$key" "$key.corrupt.$(date --iso-8601=seconds)"
          fi
          jq --null-input --arg name "$key" \
            '{version: 1, minor_version: 1, key: $name, data: {}}' >"$key.new"
          mv "$key.new" "$key"
        fi
        # 書き込みの途中で止まっても元の内容を失わないように、別のファイルに書いてから置き換える。
        jq "$@" "$key" >"$key.new"
        mv "$key.new" "$key"
      '';
    };
    defaultText = lib.literalMD "状態のファイルを`jq`で書き換えるコマンド";
    description = ''
      `.storage`のファイルの名前と、`jq`の引数を受け取って、そのファイルを書き換えるコマンド。
      ファイルが無いか壊れていれば、`data`が空のファイルを最初の版の形で作ってから書き換える。
    '';
  };
}
