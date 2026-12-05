/**
  アクセラレータごとに、役割から実際のモデル名を引く表。

  型: { cuda = { general, freedom, translate }; cpu = { general, freedom, translate }; embedding; }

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
    NixOSのホストでも`nixos/ollama`をimportしていないcreepとSSD0086には、
    `local.ollama`というオプション自体が存在しない。
    参照できない構成のためにリテラルのフォールバックを書くと、
    結局モデル名が二重に書かれることになる。

    素のデータをここへ置いて双方がimportすれば、
    どの構成からも同じ一覧を引ける。
*/
{
  # どのモデルもKVキャッシュまで含めて全層がVRAMに載るものを選び、
  # 互いに同時には載せずに入れ替わりで動かす。
  # 空きを残す量も含めたVRAMの方針は`docs/vram-policy.md`に書いている。
  cuda = {
    general = [
      # Googleの31Bのdense。visionに対応する。
      # registryの既定タグ`gemma4:31b`をblobのダイジェストで固定して組み立てたもの。
      # Q4_K_Mの本体にMTPのドラフトと投影器が付く。
      #
      # bulletでの実測(KVキャッシュq8_0, context 131072)は以下の通り。
      # - llama-server: 28.1GiBで全層がGPUに載る
      # - VRAMの空き: 1.6GiB
      # - 生成速度: 同じ条件で2回測って123.3と132.4トークン/秒
      # 一段上のq8_0は本体だけで30.39GiBあり、KVキャッシュを載せる余地が無い。
      "gemma4-31b-mtp:q4_k_m"
      # Alibabaの35B(active 3B)のMoE。visionに対応する。
      # registryの`qwen4:35b-a3b-q4_K_M`をblobのダイジェストで固定して組み立てたもの。
      #
      # bulletでの実測(KVキャッシュq8_0, context 147456)は以下の通り。
      # - llama-server: 25.8GiBで全層がGPUに載る
      # - VRAMの空き: 5.6GiB
      # - 生成速度: thinkingを切ったコードで327.7と334.7トークン/秒
      # GGUFは36GBあるが、
      # そのうち13.1GiBのn-gram埋め込み(PLE)のテーブルは、
      # llama.cppがVRAMへ載せずにメインメモリから必要な行だけを読む。
      # registryに他の量子化はq4_K_Mより上だとbf16しか無く、
      # `nvfp4`はApple silicon向けのMLXの形式なのでCUDAでは使えない。
      "qwen4-35b-a3b-mtp:q4_k_m"
    ];
    # Qwen4-35B-A3Bから拒否挙動を除去したもの。
    # 選んだ理由は`nixos/ollama/model.nix`に書いてある。
    # bulletでの実測は素のQwen4とほぼ同じで、
    # VRAMの空きは4.7GiB残り、thinkingを切ったコードで約320トークン/秒出る。
    freedom = [ "qwen4-35b-a3b-uncensored-mtp:q4_k_m" ];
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
    general = [
      # CUDAのホストと同じactive 3BのMoE。
      # bulletでGPUを使わずに動かすと約23GiBのメモリに収まり、
      # コンテナのMemoryHigh(全体の50%)の範囲で動く。
      "qwen4-35b-a3b-mtp:q4_k_m"
    ];
    # CUDAのホストと同じもの。
    # 汎用モデルと同じactive 3BのMoEなのでCPUでも同じように動く。
    freedom = [ "qwen4-35b-a3b-uncensored-mtp:q4_k_m" ];
    # 31BのdenseはCPUでは待っていられる速度が出ないので8Bにする。
    # 配布元の評価では8Bと31Bの翻訳精度の差は小さい。
    translate = [ "plamo-3-translate-8b:q4_k_m" ];
  };
  # RAGの埋め込みに使うモデル。
  # アクセラレータ別にしない理由は`nixos/ollama/option.nix`のオプションの説明にある。
  #
  # モデルの選定はblue-promptのKnowledge 10011チャンクと20問での実測に基づく。
  # multilingual-e5-largeはtop3命中率0.70/MRR 0.605で、
  # sentence-transformersのfp32とGGUFのq8_0で精度は変わらない。
  # 量子化をq8_0にするのは、
  # f16との精度差が無い一方で、
  # 帯域で頭打ちになる6コアのseminarではq8_0の方が速いため。
  embedding = [ "multilingual-e5-large:q8_0" ];
}
