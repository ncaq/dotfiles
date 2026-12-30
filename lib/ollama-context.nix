/**
  Ollamaのモデルごとのcontextの長さと、その配分。

  型: {
    requiredVramMiB = { vram32GiB = Int; cpu = Int; };
    length = { vram32GiB = AttrSet; cpu = AttrSet; };
    budget = Int -> { context, output, history };
  }

  home-managerのOpenCodeの設定(`home/core/opencode-ollama.nix`)もこれらを必要とするため、
  実体をここへ置く。
  home-managerからNixOSの`config`を引けない理由は、
  `lib/ollama-model-names.nix`の先頭に書いてある。
*/
{ lib }:
let
  gpuSpecs = import ./gpu-specs.nix { inherit lib; };
  modelNames = import ./ollama-model-names.nix;

  # 翻訳の役割のモデルの長さ。
  # PLaMo 3 Translateの学習時の最大長は入力と出力の合計で32768トークンなので、
  # それ以上伸ばしても長文の翻訳は保証されず、
  # KVキャッシュがメモリを余計に占めるだけになる。
  # CPUで推論するホストの8Bも同じ理由で同じ長さにする。
  translateLength = 32768;

  # 構成ごとの、Ollamaに使わせるVRAMの量の下限。
  # 計算で見積もった量ではなく、`length`の長さを実測したGPUの全体の量を書く。
  # それより少ないGPUで同じ長さが載ることは確かめていない。
  requiredVramMiB = {
    vram32GiB = gpuSpecs."GB202 [GeForce RTX 5090]".vramMiB;
    cpu = 0;
  };

  # 構成ごとに、モデル名からcontextの長さを引く表。
  # `lib/ollama-model-names.nix`のその構成の全てのモデルを、過不足なく持つ。
  # `nixos/ollama/model.nix`がモデルの`num_ctx`へ焼き込み、
  # OpenCodeの設定がハーネスへ伝える。
  length = {
    # GPUで推論する構成では、
    # モデルごとに全層がGPUに載り、
    # VRAMの空きが`docs/vram-policy.md`の0.5GiB前後残る最大の長さを4096刻みで選ぶ。
    # KVキャッシュの大きさはモデルの構造で大きく違うので、
    # 全てのモデルで共通の長さにすると一番伸ばせないモデルに揃うことになる。
    #
    # 以下の実測はKVキャッシュq8_0で、
    # bulletのデスクトップがモデルを載せずに約1.24GiBのVRAMを使っている状態で、
    # ComfyUIのコンテナを止めて測った。
    # 4KのディスプレイをXで4枚繋いで、普段のアプリケーションを開いている状態である。
    #
    # どのモデルもvisionに対応するので、
    # 空きは`docs/vram-policy.md`の通り、
    # そのモデルの画素数の上限に達する画像を符号化した後に測る。
    # 画像の符号化でVRAMが足りないと、
    # 500かsegfaultによるunexpected EOFか、
    # 中身が空の成功の応答が返る。
    # ref https://github.com/ncaq/dotfiles/issues/2011
    #
    # llama.cppは読み込みの時に空きを見積もって、
    # 足りなければMoEのエキスパートなどをメインメモリへ移す。
    # 移すと全層がGPUに載っていても生成は遅くなる。
    # この見積もりの余裕がほとんど無い長さは、
    # デスクトップのVRAMの使用量がわずかに増えただけで遅くなるので避ける。
    vram32GiB = {
      # 画素数の上限は1179648で、
      # 投影器の計算用の領域は読み込みの時の150.63MiBから、
      # 上限の画像で約290MiBへ確保し直される。
      # 159744で上限の画像を符号化した後のVRAMの空きは0.58GiB。
      # 163840ではテキストの空きが0.62GiBあっても、画像の符号化で確保に失敗する。
      # 速度は147456でも172032でも約178トークン/秒で変わらない。
      #
      # llama.cppの見積もりはMTPのドラフトを測れずに除外していて、
      # 約2.7GiB少なく見積もる。
      # そのため長すぎても読み込みは黙って通り、
      # 読み込みの時の投影器の確保の失敗も無視されて、
      # 画像を渡した時に初めて落ちる。
      "gemma4-31b-mtp:q4_k_m" = 159744;
      # KVキャッシュを持つ層が41層のうち10層だけなので、
      # 他のモデルよりずっと長く伸ばせる。
      # 画素数の上限は4194304。
      # 311296で上限の画像を符号化した後のVRAMの空きは0.56GiBで、
      # llama.cppの見積もりの余裕は143MiB。
      # 315392では見積もりの余裕が57MiB、空きが0.47GiBになる。
      # 余裕が無くなるとエキスパートの一部がメインメモリへ移り、
      # 生成が大きく遅くなる。
      "qwen4-35b-a3b-uncensored-mtp:q4_k_m" = 311296;
      "plamo-3-translate-31b:q4_k_m" = translateLength;
    };
    # CPUで推論するホストでは伸ばしても生成速度は落ちず、
    # 制約になるのはコンテナのMemoryHigh(全体の50%で約31GiB)の方である。
    # 細かく詰めても使い道が無いので、対話に使うモデルは全て163840にする。
    # bulletでGPUを使わずに測ると、
    # この長さでQwen4の拒否除去版は約26GiBに収まる。
    cpu =
      builtins.listToAttrs (
        map (name: {
          inherit name;
          value = 163840;
        }) modelNames.cpu.general
      )
      // builtins.listToAttrs (
        map (name: {
          inherit name;
          value = translateLength;
        }) modelNames.cpu.translate
      );
  };

  # 長さを1回の応答と会話の履歴へ配分する。
  # llama.cppのcontextはプロンプトと生成したトークンの両方を含むため、
  # ハーネスへ伝える「会話を圧縮し始める大きさ」と「1回の応答の上限」は、
  # 足してcontextに収まっていなければならない。
  # 片方をcontextそのものにしてしまうと、
  # 長い会話で長い応答を生成した瞬間に合計が溢れる。
  budget =
    contextLength:
    let
      # 1回の応答に使ってよい上限。
      #
      # 比率の1/4は、
      # 対話に使う汎用のモデルのうち最も短いものでも、
      # `output`がClaude Codeが未知のモデルに使う既定の32000を超え、
      # 思考を出力するモデルでも1回の応答が収まる大きさとして選んだ。
      # 翻訳のモデルは学習時の長さに縛られていて対話には使わないので、この根拠の対象にしない。
      output = contextLength / 4;
    in
    {
      # モデルが一度に保持できるトークンの総数。
      context = contextLength;
      inherit output;
      # 会話の履歴に使ってよい上限。
      # 応答の分を引いてあるので、生成しきってもcontextに収まる。
      # この引き算で導くことが`output + history == context`の保証である。
      # 両方に比率を書くと、片方だけ直した時に合計が溢れる。
      history = contextLength - output;
    };

  # 構成の全ての役割に現れるモデル名。
  roleModels =
    profile:
    let
      roles = modelNames.${profile};
    in
    roles.general ++ roles.translate;
  sortedUnique =
    names:
    builtins.sort builtins.lessThan (
      builtins.attrNames (
        builtins.listToAttrs (
          map (name: {
            inherit name;
            value = null;
          }) names
        )
      )
    );
in
# 長さの表とモデル名の表はモデル名を二重に書くことになる。
# 片方だけ書き換えると、
# 長さの無いモデルが`num_ctx`無しで登録されたり、
# 誰も使わない長さが残ったりするので、
# どの構成でも過不足が無いことを確かめる。
assert builtins.all (
  profile:
  sortedUnique (roleModels profile) == builtins.attrNames length.${profile}
  || throw "${profile}の長さの表と`lib/ollama-model-names.nix`のモデルが一致しません"
) (builtins.attrNames length);
# VRAMの量の無い構成は選ばれないまま残るので、過不足が無いことを確かめる。
assert
  builtins.attrNames requiredVramMiB == builtins.attrNames length
  || throw "`requiredVramMiB`と`length`の構成が一致しません";
# `budget`の配分が、足してcontextに収まることを確かめる。
assert builtins.all (
  profile:
  builtins.all (
    contextLength:
    let
      b = budget contextLength;
    in
    b.context == contextLength && b.output + b.history == b.context
    || throw "長さ${toString contextLength}の配分の合計がcontextと一致しません"
  ) (builtins.attrValues length.${profile})
) (builtins.attrNames length);
# 長さを変えた時に`budget`の比率の根拠が崩れても評価は黙って通ってしまうので、
# 対話に使うモデルの応答の上限がClaude Codeの既定の32000を下回らないことを確かめる。
assert builtins.all (
  profile:
  builtins.all (
    model:
    (budget length.${profile}.${model}).output >= 32000
    || throw "${profile}の${model}の応答の上限がClaude Codeの既定の32000を下回っています"
  ) modelNames.${profile}.general
) (builtins.attrNames length);
{
  inherit requiredVramMiB length budget;
}
