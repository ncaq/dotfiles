# MuseのVMではユーザのsystemdが動いていないので、
# 購読をユーザサービスではなくactivationで行います。
{
  programs.git-repo-subscribe.subscribeOnActivation = true;
}
