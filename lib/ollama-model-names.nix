/**
  Ollamaに使わせるVRAMの量で分けた構成ごとに、役割から実際のモデル名を引く表。

  型: { vram32GiB = { general, translate }; cpu = { general, translate }; }

  それぞれの構成に要るVRAMの量は`lib/ollama-context.nix`の`requiredVramMiB`にある。

  NixOSモジュールからは`localLib.ollamaModelNames`を直接読まず、
  `nixos/ollama/model.nix`がここから設定する`local.ollama.models`を参照すること。
  役割の意味と、
  自ホスト向けの`hostModels`との使い分けは`nixos/ollama/option.nix`が説明している。

  なぜNixOSのオプションではなくここに置くか:
    home-managerの設定もモデル名を必要とする。
    OpenCodeのproviderはtailnet越しにbulletのOllamaを指すため、
    載せるモデルの一覧が要る。

    home-managerからNixOSの`config`を引く`osConfig`は、
    このリポジトリの全ての構成では使えない。
    `homeConfigurations`とnix-on-droidはNixOSモジュール経由ではないので`null`になり、
    NixOSのホストでも`nixos/ollama`をimportしているのはbulletとseminarだけで、
    他のホストには`local.ollama`というオプション自体が存在しない。
    参照できない構成のためにリテラルのフォールバックを書くと、
    結局モデル名が二重に書かれることになる。

    素のデータをここへ置いて双方がimportすれば、
    どの構成からも同じ一覧を引ける。
*/
let
  # Alibabaの35B(active 3B)のMoEであるQwen4-35B-A3Bから、
  # 拒否挙動を除去したもの。visionに対応する。
  # 選んだ理由は`nixos/ollama/model.nix`に書いてある。
  # bulletでの生成速度は、thinkingを切ったコードで約310トークン/秒。
  # n-gram埋め込み(PLE)のテーブルは、
  # llama.cppがVRAMへ載せずにメインメモリから必要な行だけを読む。
  qwen4Uncensored = "qwen4-35b-a3b-uncensored-mtp:q4_k_m";
in
{
  # モデルごとのcontextの長さとVRAMの空きの実測は`lib/ollama-context.nix`にある。
  vram32GiB = {
    general = [
      # Googleの31Bのdense。visionに対応する。
      # 一段上のq8_0は本体だけで30.39GiBあり、KVキャッシュを載せる余地が無い。
      "gemma4-31b-mtp:q4_k_m"
      qwen4Uncensored
    ];
    # 配布元の評価ではQ4_K_MとBF16の翻訳精度の差は誤差の範囲に収まる。
    # 19.5GBあるので汎用モデルとは同時にVRAMへ載らないが、
    # 他のモデルと同じく入れ替わりで動く。
    translate = [ "plamo-3-translate-31b:q4_k_m" ];
  };
  # CPUの推論はメモリ帯域で頭打ちになり、
  # 1トークンごとに読み出す重みの量がそのまま速度を決める。
  # 総パラメータではなくactive parameterが効くため、
  # 基本的に同じ品質帯ならdenseよりMoEの方が圧倒的に速い。
  cpu = {
    # `vram32GiB`と同じactive 3BのMoE。
    general = [ qwen4Uncensored ];
    # 31BのdenseはCPUでは待っていられる速度が出ないので8Bにする。
    # 配布元の評価では8Bと31Bの翻訳精度の差は小さい。
    translate = [ "plamo-3-translate-8b:q4_k_m" ];
  };
}
