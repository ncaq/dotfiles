# ComfyUIのカスタムノードのComfyUI-Lora-Manager。
#
# Civitaiからの取得、プレビュー、トリガワード、レシピを一元管理する。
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
  pythonDependencies = localLib.pythonRequirements {
    requirements = builtins.readFile "${src}/requirements.txt";
  };
in
src.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    inherit pythonDependencies;
  };
})
