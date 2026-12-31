# 計算を任せるGPUのドライバ。
# 画面は内蔵GPUから出して、VRAMを描画に使わない。
#
# 埋め込みのサーバ(`embedding.nix`)が使う。
# Ollamaには割り当てていない(`local.ollama.vramMiB`が既定の0)。
# ここのモデルはCPUでも足りる速さが出る。
{
  hardware.nvidia = {
    open = true;
    # GUIの設定ツール。画面を使わないサーバには要らない。
    nvidiaSettings = false;
  };
}
