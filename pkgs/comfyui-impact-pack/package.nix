# ComfyUIのカスタムノードのComfyUI-Impact-Pack。
#
# FaceDetailerなどのディテール修復ノード群(ADetailer相当)を提供する。
# 検出器は`comfyui-impact-subpack`の方にある。
{
  fetchFromGitHub,
  localLib,
}:
let
  src = fetchFromGitHub {
    owner = "ltdrdata";
    repo = "ComfyUI-Impact-Pack";
    # 版を上げた時は、
    # `nixos/host/bullet/comfyui/workflow/`でFaceDetailerのwidgets_valuesを書いている所が、
    # 新しい版の定義と合っているかを確かめる。
    tag = "9.3.1";
    hash = "sha256-RcfjoTEk6rJ0a9Hm/HC6sPP2mfPlfLh1zPOUwyo9qxQ=";
  };
  pythonDependencies = localLib.pythonRequirements {
    requirements = builtins.readFile "${src}/requirements.txt";
    overrides = {
      # 読み込みの時点でimportされるが、nixpkgsに無いので隣で組む。
      segment-anything = pythonPkgs: pythonPkgs.callPackage ./segment-anything.nix { };
    };
  };
in
# ソースをそのまま配置するだけなので、取得したソースそのものをパッケージにする。
src.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    inherit pythonDependencies;
  };
})
