# ComfyUIのカスタムノードのComfyUI-Impact-Subpack。
#
# UltralyticsDetectorProvider(YOLOによる顔検出)を提供する。
# FaceDetailerに検出器を渡すために必要。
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
    owner = "ltdrdata";
    repo = "ComfyUI-Impact-Subpack";
    tag = "1.3.6";
    hash = "sha256-/px05e4JcvhVe2DGC+6UqjbHxoA/IvB55gjKXmsDZa4=";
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
