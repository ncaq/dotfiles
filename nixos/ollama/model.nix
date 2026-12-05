# Ollamaに読み込ませるモデルの定義。
#
# CUDAのホストでモデルや量子化やcontextの長さを選ぶ時は、
# `docs/vram-policy.md`の方針に従う。
{
  lib,
  pkgs,
  config,
  localLib,
  ...
}:
let
  enableCuda = config.local.ollama.enableCuda;
  fetchHuggingFace = localLib.fetchHuggingFace pkgs;
  # CLIと同じstoreのパスを使うため、取得の定義は`lib/`で共有している。
  plamoTranslateModel = localLib.plamoTranslateModel pkgs;
  # Qwen4のモデルに共通のパラメータ。
  # GGUFから自前で組み立てるとregistryのparamsレイヤが付いてこないので明示する。
  #
  # サンプリングはQwen4公式のThinking Mode向けの推奨で、
  # Ollamaの既定値(temperature 0.8, top_k 40, top_p 0.9, repeat_penalty 1.1)とは異なる。
  # 公式はthinkingを切る場合にtemperature 0.7とtop_p 0.80とpresence_penalty 1.5を勧めているので、
  # 思考を止めて使いたい呼び出し側は自分で上書きする必要がある。
  qwen4Parameters = {
    # MTPのドラフトヘッドを持つGGUFでも、これを指定しないと投機的デコーディングが動かない。
    #
    # registryの値は4だが2へ下げる。
    # bulletでthinkingを切って2048トークンを生成すると、
    # コードは0が233、2が331、4が282トークン/秒、
    # 日本語の散文は0が232、2が240、4が197トークン/秒で、
    # 4は日本語ではドラフトを使わないより遅い。
    # 日本語の散文だけなら1の方が少し速いが、
    # thinkingを有効にして測るとコードも日本語も2が上回った。
    # bulletでGPUを使わずに測っても2はドラフトを使わないより速かったので、
    # CPUで推論するホストにも同じ値を使う。
    draft_num_predict = 2;
    min_p = 0;
    presence_penalty = 0;
    repeat_penalty = 1;
    temperature = 1;
    top_k = 20;
    top_p = 0.95;
  };
  # Ollama registryのblobを取得する。
  # blobはダイジェストで指定され中身がそのsha256なので、
  # ダイジェストをそのままハッシュに使えてタグの差し替えに影響されない。
  fetchOllamaBlob =
    {
      name,
      model,
      digest,
    }:
    pkgs.fetchurl {
      inherit name;
      url = "https://registry.ollama.ai/v2/library/${model}/blobs/sha256:${digest}";
      hash = "sha256:${digest}";
    };
  # アクセラレータごとに、役割から実際のモデル名を引く表。
  # home-managerの設定もこれを読むため、実体は`lib/`に置いている。
  # 理由はそのファイルの先頭に書いてある。
  modelNames = localLib.ollamaModelNames;
  # PLaMo 3 Translateの配布元が推奨する生成の設定。
  # 8Bにも同じ設定を使う。
  #
  # 翻訳文の終わりにモデルは`<|plamo:tag|>`か`<|plamo:bos|>`を出す。
  # 後者はGGUFのeosなので、停止文字列として足すのは前者だけでよい。
  #
  # チャットテンプレートはGGUFに埋め込まれたJinjaをOllamaがllama-serverへ渡して使う。
  # Ollamaは`chat_template_kwargs`を受け取れないので、
  # 訳す言語などは先頭のsystemメッセージに`[plamo-translate]`の形式で書く。
  # 省略すると日本語と英語の間で自動的に向きを切り替える。
  #
  # 配布元のGGUFには`yarn_truncate=false`の設定が入っているが、
  # 今のllama.cppはまだこれを解釈しないため、
  # 長文では配布元の想定と少しずれた訳になる場合がある。
  # 公式のCLIはllama-serverへyarnの引数を直接渡して回避しているが、
  # Ollamaにはその引数を渡す手段が無い。
  plamoTranslateParameters = {
    stop = "<|plamo:tag|>";
    temperature = 0;
  };
  # contextの長さは役割のモデルごとに決めてあり、
  # `num_ctx`としてModelfileへ焼き込む。
  # 役割の無い埋め込みのモデルは長さを持たないので付けない。
  ggufModels = lib.mapAttrs (
    name: model:
    model
    // {
      parameters =
        lib.optionalAttrs (config.local.ollama.contextLength ? ${name}) {
          num_ctx = config.local.ollama.contextLength.${name};
        }
        // model.parameters;
    }
  ) declaredGgufModels;
  declaredGgufModels =
    lib.optionalAttrs enableCuda {
      # registryの`gemma4:31b`と同じものを、
      # タグではなくblobのダイジェストで固定して組み立てる。
      # タグは上流で差し替わり得て、
      # VRAMの空きが少ないので中身が変わると溢れるかもしれないためである。
      # 本体と投影器とMTPのドラフトのblob、
      # およびTEMPLATEとRENDERERとPARSERとparamsは、
      # 2026-11-13時点のタグのマニフェストと`ollama show --modelfile`の内容に揃えてある。
      "gemma4-31b-mtp:q4_k_m" = {
        sources = [
          (fetchOllamaBlob {
            name = "gemma4-31b-q4_k_m.gguf";
            model = "gemma4";
            digest = "cd20f2b3f2e30239023189c04e65754b0cc7c38959665ac727461ee470df16cf";
          })
          (fetchOllamaBlob {
            name = "gemma4-31b-projector.gguf";
            model = "gemma4";
            digest = "6357a8a2d521e7b3b67d5afd3a6f5094b2712736b5bd6e1c9f17f8e4e6fae9b0";
          })
        ];
        draft = fetchOllamaBlob {
          name = "gemma4-31b-draft.gguf";
          model = "gemma4";
          digest = "9ec411cf75f3ab210708dad5adb53d98a151f2c72f0659da97892b8a0a14e3e3";
        };
        template = "{{ .Prompt }}";
        renderer = "gemma4";
        parser = "gemma4";
        parameters = {
          draft_num_predict = 3;
          temperature = 1;
          top_k = 64;
          top_p = 0.95;
        };
      };
      # 翻訳特化のPLaMo 3 Translate。
      "plamo-3-translate-31b:q4_k_m" = {
        sources = [ plamoTranslateModel."31b-q4_k_m" ];
        parameters = plamoTranslateParameters;
      };
    }
    // lib.optionalAttrs (!enableCuda) {
      # CPUで推論するホスト向けのPLaMo 3 Translate。
      "plamo-3-translate-8b:q4_k_m" = {
        sources = [ plamoTranslateModel."8b-q4_k_m" ];
        parameters = plamoTranslateParameters;
      };
    }
    // {
      # registryの`qwen4:35b-a3b-q4_K_M`と同じものを、
      # タグではなくblobのダイジェストで固定して組み立てる。
      # 固定する理由は`gemma4-31b-mtp:q4_k_m`と同じである。
      # 本体のGGUFにはMTPのドラフトヘッドとn-gram埋め込み(PLE)のテーブルが入っており、
      # 投影器だけが別のレイヤになっている。
      # 本体と投影器のblob、
      # およびRENDERERとPARSERは、
      # 2026-12-05時点のタグのマニフェストとconfigの内容に揃えてある。
      # registry版はTEMPLATEのレイヤを持たず、
      # プロンプトはOllamaのrendererが組み立てるので、
      # TEMPLATEは指定しない。
      #
      # CUDAのホストとCPUで推論するホストの両方の汎用モデルなので、
      # アクセラレータに関係なく登録する。
      "qwen4-35b-a3b-mtp:q4_k_m" = {
        sources = [
          (fetchOllamaBlob {
            name = "qwen4-35b-a3b-q4_k_m.gguf";
            model = "qwen4";
            digest = "daea797ee6a0390bb39e5326cc8655400d2adaff038a9ef663991723546af1f5";
          })
          (fetchOllamaBlob {
            name = "qwen4-35b-a3b-projector.gguf";
            model = "qwen4";
            digest = "fa3362663e3f003bf4b5af85b263beab3f9ca2deb1375b4237445cba3e159b2e";
          })
        ];
        renderer = "qwen4";
        parser = "qwen4";
        parameters = qwen4Parameters;
      };
      # Qwen4-35B-A3Bから拒否挙動を除去したもの。
      # 配布元の評価では、
      # 素のQwen4が100件中97件と99件を拒否する要求を、
      # このQ4_K_Mはthinkingを切って1件、有効にして0件しか拒否せず、
      # MMLUも素のQwen4と変わらない。
      # 書き換えたのは層8から33のresidualへ書き込むテンソルだけで、
      # n-gram埋め込みとvisionとMTPのヘッドは公式とバイト単位で同一である。
      #
      # 配布元の評価は英語だけなので日本語で確かめた。
      # 成人向けの創作、残酷な描写、ピッキングの手順、毒舌のロールプレイを頼むと、
      # 素のQwen4は毒舌のロールプレイ以外を断るか代案へ逸らしたが、
      # これはthinkingの有無に関わらず全てに応じた。
      #
      # 他の拒否除去版のうち`synthetic0x/Qwen4-35B-A3B-Heretic-GGUF`は、
      # 本体だけでは日本語などの英語以外の拒否が多く残ると配布元自身が書いている。
      # それを消すLoRAはGPQAを4ポイント下げ、OllamaのADAPTERも非推奨なので選ばない。
      #
      # MTPのドラフトヘッドは本体から切り離された別ファイルで配られているので、
      # 本体と一緒に`FROM`へ並べずに`DRAFT`へ渡す。
      # Ollamaは`nextn_predict_layers`を持つGGUFをMTPのドラフトとして扱う。
      # プロンプトはregistryのQwen4と同じくOllamaのrendererが組み立てる。
      #
      # CUDAのホストとCPUで推論するホストの両方の自由度優先のモデルなので、
      # アクセラレータに関係なく登録する。
      "qwen4-35b-a3b-uncensored-mtp:q4_k_m" = {
        sources = [
          (fetchHuggingFace {
            owner = "OpenUncensored";
            repo = "Qwen4-35B-A3B-Uncensored-GGUF";
            rev = "81a0b3d826fcfb27cdc3a04ee91df94218a451d7";
            file = "Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf";
            hash = "sha256-Fd4flQhk/6Vastz+HaBq3bac/4foNTiv7SFlAk0yngU=";
          })
          (fetchHuggingFace {
            owner = "OpenUncensored";
            repo = "Qwen4-35B-A3B-Uncensored-GGUF";
            rev = "81a0b3d826fcfb27cdc3a04ee91df94218a451d7";
            file = "mmproj-Qwen4-35B-A3B-Uncensored-BF16.gguf";
            hash = "sha256-tlXQvuYd2MeDKEDXdfwYS/Jk1gZBLxvxmWe1/SQW/q0=";
          })
        ];
        draft = fetchHuggingFace {
          owner = "OpenUncensored";
          repo = "Qwen4-35B-A3B-Uncensored-GGUF";
          rev = "81a0b3d826fcfb27cdc3a04ee91df94218a451d7";
          file = "mtp-Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf";
          hash = "sha256-gaUbqxnqBTWJtCNQQItrDYJI+0nuQQwvjQKHkduQp4A=";
        };
        renderer = "qwen4";
        parser = "qwen4";
        parameters = qwen4Parameters;
      };
      # RAGの埋め込み用モデル。CUDAの有無に関係なく全てのOllamaホストへ登録する。
      # Open WebUIからの埋め込み要求はCaddyのフェイルオーバがホストを選ぶため、
      # どちらのホストでも同じモデルが引ける必要がある。
      #
      # registryのpullではなくGGUFから組むのは`num_gpu 0`を焼き込むためである。
      # `docs/vram-policy.md`の方針に従い、
      # 埋め込みはCPUに縛ってbulletでもGPUを取り合わないようにする。
      # CPUでもGGUFはtorchのfp32より速い。
      #
      # このGGUFが正しい変換であることは、
      # 精度の実測に使ったregistryのjeffh/intfloat-multilingual-e5-large:q8_0と、
      # 同じ文書の埋め込みのコサイン一致度が平均・最小とも1.000000であることで確認した。
      # ref https://github.com/ncaq/blue-prompt/issues/171
      "multilingual-e5-large:q8_0" = {
        sources = [
          (fetchHuggingFace {
            owner = "soichisumi";
            repo = "multilingual-e5-large-Q8_0-GGUF";
            rev = "aefacc2937c5710d215b9d20e1a02f0df0f79555";
            file = "multilingual-e5-large-q8_0.gguf";
            hash = "sha256-b8CGpD+p+adm7mZDEuzy8wH/JMifhmxkk25bTFCZs74=";
          })
        ];
        parameters = {
          num_gpu = 0;
        };
      };
    };
  # 全てのアクセラレータの全ての役割に現れるモデル名。
  declaredModels =
    lib.concatMap (models: models.general ++ models.freedom ++ models.translate) [
      modelNames.cuda
      modelNames.cpu
    ]
    ++ modelNames.embedding;
  # 役割のリストに載っていない`ggufModels`の定義。
  orphanGgufModels = lib.subtractLists declaredModels (lib.attrNames ggufModels);
  # このホストの役割のモデルのうち、`ggufModels`で組み立てていないもの。
  pulledRoleModels = lib.subtractLists (lib.attrNames ggufModels) (
    with config.local.ollama.hostModels; general ++ freedom ++ translate
  );
in
{
  local.ollama = {
    models = modelNames;
    inherit ggufModels;
  };

  # 役割のリストと`ggufModels`のキーは同じ文字列を二重に書くことになる。
  # 型はどちらも文字列としか言わないので、
  # 片方の量子化タグだけを書き換えても評価は成功してしまう。
  # その場合`loadModels`の引き算が噛み合わず、
  # registryに無い名前をpullしようとして失敗するか、
  # 組み立てたモデルを誰も参照しないまま置くかのどちらかになり、
  # 実機へ適用するまで気付けない。
  assertions = [
    {
      assertion = orphanGgufModels == [ ];
      message = ''
        local.ollama.ggufModelsのキーはいずれかの役割のリストに載っている必要があります。
        載っていないキー: ${lib.concatStringsSep ", " orphanGgufModels}
      '';
    }
    # contextの長さは`ggufModels`のModelfileの`num_ctx`へ焼き込んでいる。
    # registryからpullするモデルには長さが付かずOllamaが自動で決めるので、
    # OpenCodeやClaude Codeへ伝える`lib/ollama-context.nix`の長さとずれ、
    # contextが溢れても圧縮が始まらない。
    # 評価では気付けないので、役割のモデルは全て`ggufModels`で組み立てることを確かめる。
    {
      assertion = pulledRoleModels == [ ];
      message = ''
        役割のモデルは全てlocal.ollama.ggufModelsで組み立てて、num_ctxを焼き込む必要があります。
        ggufModelsに無いモデル: ${lib.concatStringsSep ", " pulledRoleModels}
      '';
    }
  ];
}
