# コンテナ内のOllamaへ接続するCLIをホストから利用可能にする。
#
# `ollama launch <ハーネス>`はここで作った環境をそのまま子プロセスへ渡すため、
# ハーネスへ伝えたい値もこのラッパで用意する。
{
  lib,
  pkgs,
  config,
  localLib,
  ...
}:
let
  ollama = config.containers.ollama.config.services.ollama;
  inherit (config.local.ollama) contextLength hostModels;
  inherit (localLib.ollamaContext) budget;
  # モデルが分からない時に使う配分。
  # 対話に使うモデルのうち最も短いものに合わせれば、
  # どのモデルが選ばれていても溢れない。
  fallbackBudget = budget (
    lib.foldl' lib.min (lib.head chatModelLengths) (lib.tail chatModelLengths)
  );
  chatModelLengths = map (model: contextLength.${model}) (hostModels.general ++ hostModels.freedom);
  ollama-client = pkgs.writeShellApplication {
    name = "ollama";
    runtimeEnv.OLLAMA_HOST = "[::1]:${toString ollama.port}";
    # `ollama launch claude`がClaude Codeへ渡さない値をここで補う。
    #
    # ollamaはローカルのモデルでは、
    # モデルの`num_ctx`を`CLAUDE_CODE_MAX_CONTEXT_TOKENS`として渡すだけで、
    # 以下の2つは呼び出し側の環境に任せている。
    #
    # `CLAUDE_CODE_AUTO_COMPACT_WINDOW`は会話を圧縮し始める大きさ。
    # 設定しないとClaude Codeは`CLAUDE_CODE_MAX_CONTEXT_TOKENS`いっぱいまで会話を溜める。
    #
    # `CLAUDE_CODE_MAX_OUTPUT_TOKENS`は1回の応答の上限。
    # ollamaのAnthropic互換アダプタはこれを`num_predict`へそのまま渡すので、
    # モデルの生成長の上限になる。
    # Claude Codeがモデル名から上限を引けない場合の既定は32000である。
    #
    # llama.cppのcontextはプロンプトと生成したトークンの両方を含むため、
    # 圧縮の閾値をcontextそのものにすると、
    # 長い会話で長い応答を生成した瞬間に合計が溢れる。
    # 2つを足してcontextに収まるように、
    # `lib/ollama-context.nix`の配分をモデルごとに渡す。
    #
    # 長さはモデルごとに違うので、
    # `--model`で選んだモデルの配分を引く。
    # 対話でモデルを選んだ時のようにこのラッパからモデルが分からない時は、
    # 対話に使うモデルのうち最も短いものに合わせる。
    #
    # Claude Codeは圧縮の閾値を100000より小さく指定されると、
    # 100000とモデルのcontextの小さい方へ引き上げる。
    # CPUで推論するホストの長さではこれに掛かって溢れ得るが、
    # CPUでClaude Codeを動かすことは想定していないので許容する。
    #
    # どちらも呼び出し側が既に指定していればそちらを優先する。
    # 値を変えて試す時にこのラッパを組み直さずに済ませるためである。
    text = ''
      model=
      args=("$@")
      for ((i = 0; i < ''${#args[@]}; i++)); do
        case ''${args[i]} in
          --) break ;;
          --model | -m) model=''${args[i + 1]:-} ;;
          --model=*) model=''${args[i]#--model=} ;;
          -m=*) model=''${args[i]#-m=} ;;
        esac
      done

      case $model in
        ${lib.concatStringsSep "\n  " (
          lib.mapAttrsToList (
            name: length:
            let
              b = budget length;
            in
            "${lib.escapeShellArg name}) history=${toString b.history} output=${toString b.output} ;;"
          ) contextLength
        )}
        *) history=${toString fallbackBudget.history} output=${toString fallbackBudget.output} ;;
      esac

      : "''${CLAUDE_CODE_AUTO_COMPACT_WINDOW:=$history}"
      : "''${CLAUDE_CODE_MAX_OUTPUT_TOKENS:=$output}"
      export CLAUDE_CODE_AUTO_COMPACT_WINDOW CLAUDE_CODE_MAX_OUTPUT_TOKENS

      exec ${lib.getExe ollama.package} "$@"
    '';
  };
in
{
  environment.systemPackages = [ ollama-client ];
}
