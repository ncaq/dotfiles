# 日本語の音声合成モデルのIrodori-TTSを、CPUだけで動かすランタイム。
#
# `nixos/host/seminar/irodori.nix`がサーバとして使う。
{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  python3,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "irodori-cpu";
  version = "0.2.1";

  src = fetchFromGitHub {
    owner = "nyosegawa";
    repo = "irodori-cpu";
    tag = "v${finalAttrs.version}";
    hash = "sha256-2hkOhCxGv+EznMXiW1F3vV5ti6KDPpajzZa+J9OY/kY=";
  };

  # 音声の形式を指定しない要求には、MP3ではなくOpusで返す。
  # 声ならOpusの既定の64kbpsで十分な音質があり、MP3の半分の大きさで済む。
  # 上流には既定の形式を選ぶ設定が無い。
  postPatch = ''
    substituteInPlace tools/server.cpp \
      --replace-fail '"response_format", "mp3"' '"response_format", "opus"'
  '';

  nativeBuildInputs = [ cmake ];

  # 既定のターゲットは、モデルが無いと動かせない検査とベンチマークまで全てビルドする。
  buildFlags = [
    "irodori-cpu"
  ]
  ++ lib.optionals finalAttrs.finalPackage.doCheck [
    "gguf-check"
    "kernels-check"
  ];

  doCheck = true;
  nativeCheckInputs = [ python3 ];
  # 上流のCIが動かす検査のうち、ランタイムに関わるもの。
  # リリースの署名の検査は、使わない`irodori-cpu update`のものなので動かさない。
  checkPhase = ''
    runHook preCheck
    # ビルドしたマシンのCPUで使える命令の計算を、命令に頼らない計算と比べる。
    ./kernels-check
    ./gguf-check
    # 特定のCPUの命令が、そのCPUでだけ呼ばれる場所に収まっていることを確かめる。
    # 漏れていると、命令を持たないCPUで異常終了する。
    python3 ../tests/isa-audit.py ./irodori-cpu
    runHook postCheck
  '';

  # 上流のCMakeにはインストールの定義が無い。
  installPhase = ''
    runHook preInstall
    install -Dm755 irodori-cpu -t "$out/bin"
    runHook postInstall
  '';

  meta = {
    description = "Fast CPU runtime for the Japanese text-to-speech model Irodori-TTS";
    homepage = "https://github.com/nyosegawa/irodori-cpu";
    license = lib.licenses.asl20;
    mainProgram = "irodori-cpu";
    platforms = lib.platforms.linux;
  };
})
