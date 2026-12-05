/**
  Ollamaのモデルごとのcontextの長さと、その配分。

  型: { length = { cuda = AttrSet; cpu = AttrSet; }; budget = Int -> { context, output, history }; }

  `length`はアクセラレータごとに、モデル名からcontextの長さを引く表。
  `lib/ollama-model-names.nix`のそのアクセラレータの全てのモデルを、過不足なく持つ。
  `nixos/ollama/model.nix`がモデルの`num_ctx`へ焼き込み、
  OpenCodeの設定がハーネスへ伝える。

  `budget`はその長さを1回の応答と会話の履歴へ配分する。
  llama.cppのcontextはプロンプトと生成したトークンの両方を含むため、
  ハーネスへ伝える「会話を圧縮し始める大きさ」と「1回の応答の上限」は、
  足してcontextに収まっていなければならない。
  片方をcontextそのものにしてしまうと、
  長い会話で長い応答を生成した瞬間に合計が溢れる。

  比率の1/4は、
  CUDAのホストで最も短いモデルでも`output`がClaude Codeが未知のモデルに使う既定の32000を超え、
  思考を出力するモデルでも1回の応答が収まる大きさとして選んだ。
  CPUのホストでは`output`は8192で既定を大きく下回るが、
  contextが小さいホストで応答へ既定分を確保すると履歴がほとんど残らず、
  会話が数往復で圧縮に入ってしまうので、1回の応答の長さより会話の長さを優先する。
  そもそもCPU推論は毎秒20トークン程度なので、
  8192トークンでも書き切るのに数分かかる。

  home-managerの設定もこれらを必要とするため実体をここへ置く。
  OpenCodeはOllamaのモデルの長さを`/api/show`のGGUFの最大長から推測するため、
  実際に動かしている長さを`limit`で教える必要がある。
  home-managerからNixOSの`config`を引けない理由は、
  `lib/ollama-model-names.nix`の先頭に書いてある。

  長さを変えた時に上の前提が崩れても評価は黙って通ってしまうので、
  末尾の`assert`で確かめている。
  `lib`を受け取らないファイルなので、メッセージは`throw`で出す。
*/
let
  modelNames = import ./ollama-model-names.nix;

  # 翻訳の役割のモデルの長さ。
  # PLaMo 3 Translateの学習時の最大長は入力と出力の合計で32768トークンなので、
  # それ以上伸ばしても長文の翻訳は保証されず、
  # KVキャッシュがメモリを余計に占めるだけになる。
  # CPUで推論するホストの8Bも同じ理由で同じ長さにする。
  translateLength = 32768;

  length = {
    # CUDAのホストでは、
    # モデルごとに全層がGPUに載り、
    # VRAMの空きが`docs/vram-policy.md`の0.5GiB前後残る最大の長さを8192刻みで選ぶ。
    # KVキャッシュの大きさはモデルの構造で大きく違うので、
    # 全てのモデルで共通の長さにすると一番伸ばせないモデルに揃うことになる。
    #
    # 以下の実測はKVキャッシュq8_0で、
    # bulletのデスクトップがモデルを載せずに約0.47GiBのVRAMを使っている状態で測った。
    #
    # llama.cppは読み込みの時に空きを見積もって、
    # 足りなければMoEのエキスパートなどをメインメモリへ移す。
    # 移すと全層がGPUに載っていても生成は遅くなる。
    # この見積もりの余裕がほとんど無い長さは、
    # デスクトップのVRAMの使用量がわずかに増えただけで遅くなるので避ける。
    cuda = {
      # 167936でVRAMの空きは0.66GiB、172032では0.42GiB。
      # 速度は147456でも172032でも約178トークン/秒で変わらない。
      "gemma4-31b-mtp:q4_k_m" = 167936;
      # KVキャッシュを持つ層が41層のうち10層だけなので、
      # 他のモデルよりずっと長く伸ばせる。
      # 385024でVRAMの空きは0.67GiB。
      # 393216でも空きは0.50GiBあるが、
      # llama.cppの見積もりの余裕が18MiBしかない。
      # 409600からはエキスパートの一部がメインメモリへ移り、
      # 速度が約330から約220トークン/秒へ落ちる。
      "qwen4-35b-a3b-mtp:q4_k_m" = 385024;
      # 素のQwen4と違ってMTPのドラフトヘッドを別のモデルとして読み込むので、
      # 同じ長さでもVRAMの空きが0.86GiB少ない。
      # 344064でVRAMの空きは0.65GiB。
      # 352256は見積もりの余裕が19MiBしかなく、
      # 360448からはエキスパートの一部がメインメモリへ移る。
      "qwen4-35b-a3b-uncensored-mtp:q4_k_m" = 344064;
      "plamo-3-translate-31b:q4_k_m" = translateLength;
    };
    # CPUで推論するホストでは伸ばしても生成速度は落ちず、
    # 制約になるのはコンテナのMemoryHigh(全体の50%で約31GiB)の方である。
    # 細かく詰めても使い道が無いので、全てのモデルで32768にする。
    # bulletでGPUを使わずに測ると、Qwen4はこの長さで約23GiBに収まる。
    cpu =
      builtins.listToAttrs (
        map (name: {
          inherit name;
          value = 32768;
        }) (modelNames.cpu.general ++ modelNames.cpu.freedom)
      )
      // builtins.listToAttrs (
        map (name: {
          inherit name;
          value = translateLength;
        }) modelNames.cpu.translate
      );
  };

  budget =
    contextLength:
    let
      # 1回の応答に使ってよい上限。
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

  # アクセラレータの全ての役割に現れるモデル名。
  roleModels =
    accelerator:
    let
      roles = modelNames.${accelerator};
    in
    roles.general ++ roles.freedom ++ roles.translate;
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
# どちらのアクセラレータでも過不足が無いことを確かめる。
assert builtins.all (
  accelerator:
  sortedUnique (roleModels accelerator) == builtins.attrNames length.${accelerator}
  || throw "${accelerator}の長さの表と`lib/ollama-model-names.nix`のモデルが一致しません"
) (builtins.attrNames length);
# ハーネスへ伝える圧縮の閾値と応答の上限は、
# 足してcontextに収まらないと長い会話で長い応答を生成した瞬間に溢れる。
assert builtins.all (
  accelerator:
  builtins.all (
    contextLength:
    let
      b = budget contextLength;
    in
    b.context == contextLength && b.output + b.history == b.context
    || throw "長さ${toString contextLength}の配分の合計がcontextと一致しません"
  ) (builtins.attrValues length.${accelerator})
) (builtins.attrNames length);
{
  inherit length budget;
}
