# PLaMo Translateでローカル翻訳するCLI。
#
# 推論を任せる`llama-server`とモデルはホストのハードウェアに合わせて選ぶ。
# PLaMo 3を読み込むllama.cppはunstableから取る。
# トークナイザ`plamo3`を読めるのはv0.7.0からである。
# stableの9190は上流がタグを`b9190`の連番から`v0.1.0`以降の形式へ変える前の版で、v0.7.0より古い。
# <https://github.com/ggml-org/llama.cpp/pull/30045>
#
# 知っているホストではOllamaと同じstoreのGGUFをパスで渡す。
# パスで渡すと上流は既定のドラフトを自動では付けないので、
# 使うドラフトも明示する。
{
  lib,
  pkgs,
  pkgs-unstable,
  osConfig ? null,
  localLib,
  ...
}:
let
  # 空文字列はどのホスト名とも一致しないので、
  # NixOSの外のhome-managerでは下の既定の設定になる。
  # `null`を属性名に使うと`or`へ届く前に型エラーになる。
  hostName = osConfig.networking.hostName or "";
  plamoTranslateModel = localLib.plamoTranslateModel pkgs;
  setting =
    {
      # RTX 5090で速度を優先するのでCUDA版にする。
      # Vulkan版でもNVIDIAのGPUで動くが、
      # 行列積のカーネルはCUDA版の方が最適化されている。
      # CUDA版はどのキャッシュにも無く手元でビルドすることになるので、
      # nvccに渡すアーキテクチャをこのGPUのsm_120だけに絞ってビルド時間を抑える。
      # VRAMに余裕があるので最も精度の高い31Bを使う。
      bullet = {
        llama-cpp = pkgs-unstable.llama-cpp-cuda.overrideAttrs (old: {
          cmakeFlags =
            lib.filter (flag: builtins.match ".*CMAKE_CUDA_ARCHITECTURES.*" flag == null) old.cmakeFlags
            ++ [ (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "120") ];
        });
        model = plamoTranslateModel."31b-q4_k_m";
        # 上流が既定のモデルに付けているのと同じ0.8Bのドラフト。
        # bulletでの実測(英文93トークンを日本語の96トークンへ訳す)では、
        # CUDA版の31Bだけで72トークン/秒のところ、
        # このドラフトを足すと193トークン/秒になり、
        # 83個の提案のうち72個が受理された。
        # 同じ条件でVulkan版の31Bは64トークン/秒だった。
        draftModel = plamoTranslateModel."0.8b-q4_0";
      };
      # 内蔵のRadeon 740Mは4CUしかなく、
      # VRAMもメインメモリと共有なのでCPUと同じ帯域を取り合う。
      # 生成の速度は帯域で決まるのでGPUへ載せても大差は無いと見て、
      # キャッシュがありドライバの癖も無いCPU版を使う。
      # 実測はしていない。
      # 対話的に待てる速度を優先して上流の既定の2Bのままにする。
      # ドラフトも上流の既定と同じ0.8Bにする。
      creep = {
        inherit (pkgs-unstable) llama-cpp;
        model = plamoTranslateModel."2b-q4_k_m";
        draftModel = plamoTranslateModel."0.8b-q4_0";
      };
      # CPUで推論するのでGPUのバックエンドは要らない。
      # Ollamaの翻訳モデルと同じく、
      # CPUでも待っていられる範囲で精度を取って8Bにする。
      # Qwenのmtpと違い、0.8BのドラフトならこのホストのCPUでも速くなる。
      # 英文93トークンを日本語の91トークンへ訳す実測では、
      # 8Bだけで9.7トークン/秒のところ、
      # ドラフトを足すと18.5トークン/秒になり、
      # 82個の提案のうち67個が受理された。
      # 2Bならドラフトを足して38トークン/秒出るが、
      # 8Bでも待っていられる速さが出るので精度を優先する。
      seminar = {
        inherit (pkgs-unstable) llama-cpp;
        model = plamoTranslateModel."8b-q4_k_m";
        draftModel = plamoTranslateModel."0.8b-q4_0";
      };
    }
    .${hostName} or {
      # 知らないホストでは多くのGPUで動くVulkan版と上流の既定のモデルにする。
      llama-cpp = pkgs-unstable.llama-cpp-vulkan;
      model = null;
    };
  plamo-translate-cli = pkgs.plamo-translate-cli.override setting;
in
{
  home.packages = [ plamo-translate-cli ];

  # bulletのCUDA版はどのキャッシュにも無いので、定期的にビルドしてキャッシュへ載せる。
  # 他のホストのものはunstableのものそのままで公式のキャッシュにある。
  local.hotCacheJobs = lib.optionalAttrs (hostName == "bullet") {
    inherit (setting) llama-cpp;
  };
}
