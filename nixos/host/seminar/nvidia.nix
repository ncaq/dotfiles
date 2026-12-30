# 計算を任せるGPUのドライバ。
# 画面は内蔵GPUから出して、VRAMを描画に使わない。
#
# Ollamaには割り当てていない(`local.ollama.vramMiB`が既定の0)。
# ここのモデルはCPUでも足りる速さが出るので、文字起こしのような他の用途に空けておく。
{
  hardware.nvidia = {
    open = true;
    # GUIの設定ツール。画面を使わないサーバには要らない。
    nvidiaSettings = false;
  };
}
