# Segment Anything Model(SAM)のPythonパッケージ。
#
# nixpkgsには後継の`sam2`しか無い。
# 特定のPythonのパッケージセットに対して組むものなので、トップレベルのパッケージにはせずに、
# `package.nix`が`pythonPkgs.callPackage`で呼ぶ。
{
  lib,
  buildPythonPackage,
  fetchFromGitHub,
  setuptools,
  torch,
  torchvision,
}:
buildPythonPackage {
  pname = "segment-anything";
  version = "1.0";
  pyproject = true;

  # 上流はタグを打っていないので、コミットで固定する。
  src = fetchFromGitHub {
    owner = "facebookresearch";
    repo = "segment-anything";
    rev = "dca509fe793f601edb92606367a655c15ac00fdf";
    hash = "sha256-28XHhv/hffVIpbxJKU8wfPvDB63l93Z6r9j1vBOz/P0=";
  };

  build-system = [ setuptools ];

  # 上流は依存を宣言していないが、importの時点でこの2つを読み込む。
  dependencies = [
    torch
    torchvision
  ];

  # 上流にテストは無い。
  pythonImportsCheck = [ "segment_anything" ];

  meta = {
    description = "Segment Anything Model (SAM)";
    homepage = "https://github.com/facebookresearch/segment-anything";
    license = lib.licenses.asl20;
  };
}
