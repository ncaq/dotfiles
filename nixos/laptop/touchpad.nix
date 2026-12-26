{ pkgs, ... }:
let
  # タッチパッドの有効無効を切り替えるコマンド。
  # XMonadのキーバインドから呼び出されます。
  #
  # `xinput enable`/`xinput disable`が操作する`Device Enabled`は、
  # `sendEventsMode`とは独立した状態なので、
  # `sendEventsMode`で無効にしたタッチパッドを有効に戻せません。
  # そのため`sendEventsMode`に対応するプロパティの方を操作します。
  touchpad-toggle = pkgs.writeShellApplication {
    name = "touchpad-toggle";
    runtimeInputs = [ pkgs.xinput ];
    text = ''
      mode_property="libinput Send Events Mode Enabled"
      # プロパティの値は`disabled`, `disabled-on-external-mouse`の順の真偽値です。
      disabled_pattern="$mode_property \([0-9]+\):[[:space:]]*1"

      found=false
      ids=$(xinput list --id-only)
      for id in $ids; do
        props=$(xinput list-props "$id")
        # タップの設定を持つのはタッチパッドだけなので、デバイス名に依存せず判別できます。
        if [[ $props != *"libinput Tapping Enabled ("* ]]; then
          continue
        fi
        found=true
        if [[ $props =~ $disabled_pattern ]]; then
          xinput set-prop "$id" "$mode_property" 0 0
        else
          xinput set-prop "$id" "$mode_property" 1 0
        fi
      done

      if [[ $found == false ]]; then
        echo "touchpad-toggle: タッチパッドが見つかりません" >&2
        exit 1
      fi
    '';
  };
in
{
  # 普段はタッチパッドを使わないので、デフォルトでは無効にします。
  # 稀に使いたい時は`touchpad-toggle`で一時的に有効にします。
  services.libinput.touchpad.sendEventsMode = "disabled";

  environment.systemPackages = [ touchpad-toggle ];
}
