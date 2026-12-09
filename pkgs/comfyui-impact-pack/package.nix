# ComfyUIのカスタムノードのComfyUI-Impact-Pack。
#
# FaceDetailerなどのディテール修復ノード群(ADetailer相当)を提供する。
# 検出器は`comfyui-impact-subpack`の方にある。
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
    repo = "ComfyUI-Impact-Pack";
    # 版を上げた時は、
    # `nixos/host/bullet/comfyui/workflow/lib/standard.nix`が書いているFaceDetailerのwidgets_valuesが、
    # 新しい版の定義と合っているかを確かめる。
    tag = "9.3.1";
    hash = "sha256-RcfjoTEk6rJ0a9Hm/HC6sPP2mfPlfLh1zPOUwyo9qxQ=";
  };
  # 手書きのリストにしない理由は`lib/python-requirements.nix`に書いている。
  pythonDependencies = localLib.pythonRequirements {
    requirements = builtins.readFile "${src}/requirements.txt";
    overrides = {
      # 読み込みの時点でimportされるが、nixpkgsに無いので隣で組む。
      segment-anything = pythonPkgs: pythonPkgs.callPackage ./segment-anything.nix { };
    };
  };
in
src.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    inherit pythonDependencies;
  };
})
