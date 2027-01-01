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
    tag = "v1.3.4";
    hash = "sha256-AUmTs6sJdeL/SYRN6e7vR8wvZgNTsjneh9Q/PGsBrJs=";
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
