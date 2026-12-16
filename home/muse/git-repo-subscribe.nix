# MuseのVMではユーザのsystemdが動いていないので、
# 購読をユーザサービスではなくactivationで行います。
#
# nixpkgsとhome-managerは手元で読むためのもので、MuseのVMでは要りません。
# 特にnixpkgsは大きく、cloneに時間がかかってactivationが長く止まり、
# 永続するホームディレクトリの容量も食うので購読しません。
{
  programs.git-repo-subscribe = {
    subscribeOnActivation = true;
    repositories = {
      nixpkgs.enable = false;
      home-manager.enable = false;
    };
  };
}
