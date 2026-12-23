# ComfyUIのカスタムノードのComfyUI-Impact-Subpack。
#
# UltralyticsDetectorProvider(YOLOによる顔検出)を提供する。
# FaceDetailerに検出器を渡すために必要。
{
  fetchFromGitHub,
  localLib,
}:
let
  src = fetchFromGitHub {
    owner = "ltdrdata";
    repo = "ComfyUI-Impact-Subpack";
    tag = "1.3.6";
    hash = "sha256-/px05e4JcvhVe2DGC+6UqjbHxoA/IvB55gjKXmsDZa4=";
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
