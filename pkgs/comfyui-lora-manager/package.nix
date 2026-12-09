# ComfyUIのカスタムノードのComfyUI-Lora-Manager。
#
# Civitaiからの取得、プレビュー、トリガワード、レシピを一元管理する。
#
# ソースをそのまま配置するだけなので、取得したソースそのものをパッケージにする。
# Pythonの依存はComfyUI本体のPython環境へ足す必要があるので、
# `passthru.pythonDependencies`として出して、使う側で`services.comfyui.extraPackages`へ渡す。
{
  fetchFromGitHub,
  localLib,
}:
let
  src = fetchFromGitHub {
    owner = "willmiao";
    repo = "ComfyUI-Lora-Manager";
    tag = "v1.3.0";
    hash = "sha256-Lk10gZbYlD2XXzoccmBCcIBgzXAqFLArhmIZqHGInpc=";
  };
  # 手書きのリストにしない理由は`lib/python-requirements.nix`に書いている。
  pythonDependencies = localLib.pythonRequirements {
    requirements = builtins.readFile "${src}/requirements.txt";
  };
in
src.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    inherit pythonDependencies;
  };
})
