# このPCのハードウェア情報を、
# `plugins/ncaq-profile/skills/hardware/SKILL.md`へそのまま貼れるMarkdownのリストとして出すコマンド。
#
# `home/core/hardware.nix`でPATHへ入れていて、対象のホストで引数無しで実行する。
# Android端末の方は`pkgs/android-fetch-hardware`が同じ形で出す。
#
# 普段の`fastfetch`の設定(`home/core/fastfetch.nix`)はその時の状態も見るために項目が多いので、
# ここではハードウェアの説明に要るモジュールだけを並べた設定を持つ。
#
# fastfetchを呼んで行頭に`- `を付けるだけなので、シェルスクリプトにしています。
{
  lib,
  formats,
  runCommand,
  writeShellApplication,
  writeShellScriptBin,
  fastfetch,
}:
let
  config = (formats.json { }).generate "fastfetch-hardware.json" {
    "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/master/doc/json_schema.json";
    logo = "none";
    modules = [
      "title"
      {
        type = "custom";
        outputColor = "#FF00FF";
        format = "Core Software";
      }
      "os"
      "kernel"
      "bios"
      "bootmgr"
      "initsystem"
      "lm"
      "shell"
      "de"
      "wm"
      "terminal"
      "locale"
      {
        type = "custom";
        outputColor = "#FF00FF";
        format = "Core Hardware";
      }
      "host"
      "board"
      "tpm"
      {
        type = "custom";
        outputColor = "#FF00FF";
        format = "Computing";
      }
      "cpu"
      "gpu"
      "vulkan"
      "opengl"
      "opencl"
      # 使用量は日々変わるので、搭載している量だけを出す。
      {
        type = "memory";
        format = "{total}";
      }
      {
        type = "swap";
        format = "{total}";
      }
      {
        type = "disk";
        showSubvolumes = false;
      }
      {
        type = "custom";
        outputColor = "#FF00FF";
        format = "Output";
      }
      "display"
      "brightness"
      "font"
      "sound"
      {
        type = "custom";
        outputColor = "#FF00FF";
        format = "Input";
      }
      "keyboard"
      "mouse"
      "camera"
      "gamepad"
    ];
  };

  mkPcFetchHardware =
    {
      # `fastfetch`コマンドを持つパッケージ。
      fastfetch,
    }:
    writeShellApplication {
      name = "pc-fetch-hardware";
      runtimeInputs = [ fastfetch ];
      meta.license = lib.licenses.mit;
      text = ''
        # `--pipe`で色付けのエスケープシーケンスを出さないようにします。
        # パイプへ出す時は自動で付きますが、端末へ出して写す時も同じ結果にします。
        fastfetch --config ${config} --pipe "$@" |
          while IFS= read -r line; do
            printf -- '- %s\n' "$line"
          done
      '';
    };

  # 渡された引数をそのまま行として出す代わりの`fastfetch`で、
  # 設定と引数の渡し方と、行頭に`- `を付けることを確かめます。
  # 実際にどの項目が出るかは動かすホストの機械に依るので見ません。
  commandTest =
    let
      pcFetchHardware = mkPcFetchHardware {
        fastfetch = writeShellScriptBin "fastfetch" ''
          printf '%s\n' "$@"
        '';
      };
    in
    runCommand "pc-fetch-hardware-command-test" { nativeBuildInputs = [ pcFetchHardware ]; } ''
      expect() {
        if [ "$1" != "$2" ]; then
          echo "expected: $1" >&2
          echo "actual: $2" >&2
          exit 1
        fi
      }

      expect "- --config
      - ${config}
      - --pipe
      - --show-errors
      - two words" "$(pc-fetch-hardware --show-errors 'two words')"

      touch "$out"
    '';
in
(mkPcFetchHardware { inherit fastfetch; }).overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    tests.command = commandTest;
  };
})
