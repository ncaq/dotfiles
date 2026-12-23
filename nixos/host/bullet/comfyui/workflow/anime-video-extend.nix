# anime-videoで生成した動画を約5秒(124フレーム)延長するワークフロー。
#
# anime-videoが一度に作れるのは学習範囲の15秒までで、
# それより長い動画や、途中で指示を変えたい動画は1回では作れない。
# こちらは既存動画の最終フレームを開始画像にして続きを生成し、
# 元動画と連結して出力する継ぎ足し方式。
# 各区間の絵は直前の区間の最終ポーズに固定されるため動作が前へ進み、
# 区間ごとに動きの指示を変えて演出できる。
# 結果を確認しながら好きな回数繰り返して延長できる。
#
# 弱点は繋ぎ目で動きの勢いと音が一瞬途切れることと、
# 区間を重ねるごとに色味や質感が少しずつ劣化していくこと。
#
# 入力はanime-videoかこのワークフローが作った、音付きで24fpsの動画を前提にする。
# 音声の無い動画を入れると、元動画の音声と新区間の音声を連結する所で失敗する。
#
# モデル構成とサンプリング設定はanime-videoと同じで、
# 共通するノードの設定の理由はそちらに書いている。
{ lib, ... }:
let
  name = "anime-video-extend";
  inherit (import ./lib/builder.nix { inherit lib; })
    mkNode
    mkInput
    mkWidgetInput
    mkOutput
    mkLoraLoader
    mkAppInput
    mkAppInputWith
    mkWorkflow
    mkFilenamePrefix
    seedWidgets
    ;
  # anime-videoと同じ値にする。
  animeStylePrefix = "Anime style, 2D cel animation, flat colors.";
in
{
  local.comfyui.workflows.${name} = mkWorkflow {
    app = {
      inputs = [
        (mkAppInput 9 "file")
        (mkAppInputWith 27 "image" {
          description = "任意。延長区間の最後に到達させたいポーズ";
        })
        (mkAppInputWith 19 "text" {
          height = 160;
          description = "続きの動きとカメラワークと音。日本語でも英語でも入力可能";
        })
        (mkAppInput 13 "noise_seed")
      ];
      outputs = [ 17 ];
    };
    nodes = [
      (mkNode {
        id = 1;
        type = "UNETLoader";
        title = "MiniMax H3モデル";
        pos = [
          1130
          324
        ];
        size = [
          385
          82
        ];
        order = 0;
        outputs = [ (mkOutput "MODEL" "MODEL" [ 1 ]) ];
        widgets = [
          "minimax_h3_fl2va_pruned_int8_convrot.safetensors"
          "default" # weight_dtype
        ];
      })
      (mkNode {
        id = 29;
        type = "LoraLoaderModelOnly";
        title = "8ステップ蒸留LoRA";
        pos = [
          1130
          466
        ];
        size = [
          385
          82
        ];
        order = 1;
        inputs = [ (mkInput "model" "MODEL" 1) ];
        outputs = [ (mkOutput "MODEL" "MODEL" [ 2 ]) ];
        widgets = [
          "minimax_h3_fl2v_turbo_8step_v1.2_768p_comfyui_bf16.safetensors"
          1 # strength_model
        ];
      })
      (mkLoraLoader {
        id = 30;
        title = "LoRA";
        pos = [
          1130
          608
        ];
        order = 2;
        modelLink = 2;
        modelLinks = [ 3 ];
      })
      (mkNode {
        id = 7;
        type = "MiniMaxH3SigmaShift";
        title = "shift";
        pos = [
          1130
          1118
        ];
        size = [
          315
          82
        ];
        order = 3;
        inputs = [ (mkInput "model" "MODEL" 3) ];
        outputs = [
          (mkOutput "MODEL" "MODEL" [
            4
            5
          ])
        ];
        widgets = [
          6 # shift_video
          3 # shift_audio
        ];
      })
      (mkNode {
        id = 3;
        type = "CLIPLoader";
        pos = [
          1130
          40
        ];
        size = [
          385
          106
        ];
        order = 4;
        outputs = [ (mkOutput "CLIP" "CLIP" [ 6 ]) ];
        widgets = [
          "qwen3vl_32b_minimax_h3_int8_convrot.safetensors"
          "minimax" # type
          "default" # device
        ];
      })
      (mkNode {
        id = 4;
        type = "VAELoader";
        title = "映像のVAE";
        pos = [
          1130
          206
        ];
        size = [
          385
          58
        ];
        order = 5;
        outputs = [
          (mkOutput "VAE" "VAE" [
            7
            8
          ])
        ];
        widgets = [ "minimax_h3_video_vae_fp16.safetensors" ];
      })
      (mkNode {
        id = 31;
        type = "VAELoader";
        title = "音声のVAE";
        pos = [
          1575
          1204
        ];
        size = [
          385
          58
        ];
        order = 6;
        outputs = [ (mkOutput "VAE" "VAE" [ 9 ]) ];
        widgets = [ "minimax_h3_audio_vae_fp32.safetensors" ];
      })
      (mkNode {
        id = 9;
        type = "LoadVideo";
        title = "延長する動画";
        pos = [
          (-40)
          300
        ];
        size = [
          340
          310
        ];
        order = 7;
        outputs = [ (mkOutput "VIDEO" "VIDEO" [ 10 ]) ];
        widgets = [ "example.webm" ];
      })
      # 区間の最後に到達させたいポーズの画像。
      # 成り行き生成では5秒以内に動作が完結せず中途半端なポーズで終わって、
      # 次の継ぎ足しが破綻しやすい。
      # 扱いはanime-videoの終了ポーズの画像と同じで、
      # こちらは元動画の最終フレームを元に作っておく。
      # キーフレームを先に用意しておけば、長尺の動きを計画的に設計できる。
      (mkNode {
        id = 27;
        type = "LoadImageOptional";
        title = "終了ポーズの画像(任意)";
        pos = [
          330
          300
        ];
        size = [
          340
          314
        ];
        order = 8;
        outputs = [
          (mkOutput "IMAGE" "IMAGE" [ 11 ])
          (mkOutput "MASK" "MASK" [ ])
        ];
        widgets = [
          "(none)"
          "image"
        ];
      })
      (mkNode {
        id = 23;
        type = "GetVideoComponents";
        pos = [
          730
          490
        ];
        size = [
          240
          106
        ];
        order = 9;
        inputs = [ (mkInput "video" "VIDEO" 10) ];
        outputs = [
          (mkOutput "images" "IMAGE" [
            12
            13
          ])
          (mkOutput "audio" "AUDIO" [ 14 ])
          (mkOutput "fps" "FLOAT" [ ])
          (mkOutput "bit_depth" "COMBO" [ ])
          (mkOutput "color_space" "COMBO" [ ])
        ];
      })
      # batch_index -1は末尾からの参照。
      (mkNode {
        id = 24;
        type = "ImageFromBatch";
        title = "最終フレームを取り出す";
        pos = [
          730
          656
        ];
        size = [
          315
          106
        ];
        order = 10;
        inputs = [ (mkInput "image" "IMAGE" 12) ];
        outputs = [ (mkOutput "IMAGE" "IMAGE" [ 15 ]) ];
        widgets = [
          (-1) # batch_index
          1 # length
        ];
      })
      # 元動画は生成時に既に768p相当・32の倍数になっているので、
      # このスケールは実質恒等変換だが、
      # 手動で用意した動画を入れた場合の保険としてanime-videoと同じ経路を通す。
      (mkNode {
        id = 21;
        type = "ImageScaleToTotalPixels";
        title = "生成解像度へスケール";
        pos = [
          730
          822
        ];
        size = [
          315
          130
        ];
        order = 11;
        inputs = [ (mkInput "image" "IMAGE" 15) ];
        outputs = [
          (mkOutput "IMAGE" "IMAGE" [
            16
            17
          ])
        ];
        widgets = [
          "lanczos" # upscale_method
          0.98 # megapixels
          32 # resolution_steps
        ];
      })
      (mkNode {
        id = 22;
        type = "GetImageSize";
        pos = [
          730
          1012
        ];
        size = [
          240
          86
        ];
        order = 12;
        inputs = [ (mkInput "image" "IMAGE" 17) ];
        outputs = [
          (mkOutput "width" "INT" [ 18 ])
          (mkOutput "height" "INT" [ 19 ])
          (mkOutput "batch_size" "INT" [ ])
        ];
      })
      # 「続きから」の指示なので直前の動きから繋がる動作を書くと自然になる。
      (mkNode {
        id = 19;
        type = "TranslateTextToEnglish";
        title = "続きの動きの指示(日本語でも英語でも可)";
        pos = [
          (-40)
          40
        ];
        size = [
          420
          200
        ];
        order = 13;
        outputs = [ (mkOutput "english_text" "STRING" [ 20 ]) ];
        widgets = [
          "カメラはゆっくりと近づく。キャラクターは穏やかに微笑み、髪と服が風に揺れる。"
          "video" # context
        ];
      })
      (mkNode {
        id = 18;
        type = "StringConcatenate";
        title = "アニメスタイル指定の前置";
        pos = [
          730
          40
        ];
        size = [
          340
          130
        ];
        order = 14;
        inputs = [ (mkWidgetInput "string_b" "STRING" 20) ];
        outputs = [
          (mkOutput "STRING" "STRING" [
            21
            22
          ])
        ];
        widgets = [
          animeStylePrefix
          ""
          " " # delimiter
        ];
      })
      (mkNode {
        id = 20;
        type = "PreviewAny";
        title = "最終プロンプト";
        pos = [
          730
          230
        ];
        size = [
          340
          200
        ];
        order = 15;
        inputs = [ (mkInput "source" "*" 22) ];
      })
      (mkNode {
        id = 12;
        type = "MiniMaxH3ImageToVideo";
        pos = [
          1575
          40
        ];
        size = [
          400
          300
        ];
        order = 16;
        inputs = [
          (mkInput "clip" "CLIP" 6)
          (mkInput "vae" "VAE" 7)
          (mkInput "first_frame" "IMAGE" 16 // { shape = 7; })
          (mkInput "last_frame" "IMAGE" 11 // { shape = 7; })
          (mkWidgetInput "prompt" "STRING" 21)
          (mkWidgetInput "width" "INT" 18)
          (mkWidgetInput "height" "INT" 19)
        ];
        outputs = [
          (mkOutput "positive" "CONDITIONING" [ 23 ])
          (mkOutput "LATENT" "LATENT" [ 24 ])
        ];
        widgets = [
          "" # prompt(ソケットから上書きされる)
          1344 # width(ソケットから上書きされる)
          768 # height(ソケットから上書きされる)
          124 # length: 24fpsで約5秒
        ];
      })
      (mkNode {
        id = 13;
        type = "RandomNoise";
        pos = [
          1575
          400
        ];
        size = [
          315
          82
        ];
        order = 17;
        outputs = [ (mkOutput "NOISE" "NOISE" [ 25 ]) ];
        widgets = seedWidgets;
      })
      (mkNode {
        id = 32;
        type = "KSamplerSelect";
        pos = [
          1575
          542
        ];
        size = [
          315
          58
        ];
        order = 18;
        outputs = [ (mkOutput "SAMPLER" "SAMPLER" [ 26 ]) ];
        widgets = [ "res_multistep" ];
      })
      (mkNode {
        id = 33;
        type = "BasicScheduler";
        pos = [
          1575
          660
        ];
        size = [
          315
          106
        ];
        order = 19;
        inputs = [ (mkInput "model" "MODEL" 4) ];
        outputs = [ (mkOutput "SIGMAS" "SIGMAS" [ 27 ]) ];
        widgets = [
          "simple" # scheduler
          8 # steps
          1 # denoise
        ];
      })
      (mkNode {
        id = 34;
        type = "BasicGuider";
        pos = [
          1575
          826
        ];
        size = [
          240
          46
        ];
        order = 20;
        inputs = [
          (mkInput "model" "MODEL" 5)
          (mkInput "conditioning" "CONDITIONING" 23)
        ];
        outputs = [ (mkOutput "GUIDER" "GUIDER" [ 28 ]) ];
      })
      (mkNode {
        id = 14;
        type = "SamplerCustomAdvanced";
        pos = [
          1575
          932
        ];
        size = [
          355
          106
        ];
        order = 21;
        inputs = [
          (mkInput "noise" "NOISE" 25)
          (mkInput "guider" "GUIDER" 28)
          (mkInput "sampler" "SAMPLER" 26)
          (mkInput "sigmas" "SIGMAS" 27)
          (mkInput "latent_image" "LATENT" 24)
        ];
        outputs = [
          (mkOutput "output" "LATENT" [
            29
            30
          ])
          (mkOutput "denoised_output" "LATENT" [ ])
        ];
      })
      (mkNode {
        id = 15;
        type = "VAEDecode";
        pos = [
          1575
          1098
        ];
        size = [
          210
          46
        ];
        order = 22;
        inputs = [
          (mkInput "samples" "LATENT" 29)
          (mkInput "vae" "VAE" 8)
        ];
        outputs = [ (mkOutput "IMAGE" "IMAGE" [ 34 ]) ];
      })
      (mkNode {
        id = 35;
        type = "VAEDecodeAudio";
        pos = [
          1575
          1322
        ];
        size = [
          210
          46
        ];
        order = 23;
        inputs = [
          (mkInput "samples" "LATENT" 30)
          (mkInput "vae" "VAE" 9)
        ];
        outputs = [ (mkOutput "AUDIO" "AUDIO" [ 36 ]) ];
      })
      # 新区間の先頭フレームは元動画の最終フレームとほぼ同じ絵になるが、取り除かずにそのまま連結する。
      # 1フレームの重複をなくすことより、区間の映像と音声の長さに手を入れない単純さを取る。
      (mkNode {
        id = 26;
        type = "BatchImagesNode";
        title = "元動画と連結";
        pos = [
          2035
          40
        ];
        size = [
          240
          78
        ];
        order = 24;
        inputs = [
          (mkInput "images.image0" "IMAGE" 13)
          (mkInput "images.image1" "IMAGE" 34)
        ];
        outputs = [ (mkOutput "IMAGE" "IMAGE" [ 37 ]) ];
      })
      (mkNode {
        id = 37;
        type = "AudioConcat";
        title = "元動画の音声と連結";
        pos = [
          2035
          178
        ];
        size = [
          315
          82
        ];
        order = 25;
        inputs = [
          (mkInput "audio1" "AUDIO" 14)
          (mkInput "audio2" "AUDIO" 36)
        ];
        outputs = [ (mkOutput "AUDIO" "AUDIO" [ 38 ]) ];
        widgets = [ "after" ]; # direction
      })
      # 保存するのは元動画と連結済みの動画だけで、新区間のみの動画は保存しない。
      # 新区間だけが欲しくなった時は、連結済み動画から切り出せば得られる。
      (mkNode {
        id = 17;
        type = "SaveSvtAv1";
        title = "連結済み動画を保存";
        pos = [
          2035
          320
        ];
        size = [
          420
          470
        ];
        order = 26;
        inputs = [
          (mkInput "images" "IMAGE" 37)
          (mkInput "audio" "AUDIO" 38 // { shape = 7; })
        ];
        widgets = [
          (mkFilenamePrefix name) # filename_prefix
          24 # fps
          4 # preset
        ];
      })
    ];
    links = [
      [
        1
        1
        0
        29
        0
        "MODEL"
      ]
      [
        2
        29
        0
        30
        0
        "MODEL"
      ]
      [
        3
        30
        0
        7
        0
        "MODEL"
      ]
      [
        4
        7
        0
        33
        0
        "MODEL"
      ]
      [
        5
        7
        0
        34
        0
        "MODEL"
      ]
      [
        6
        3
        0
        12
        0
        "CLIP"
      ]
      [
        7
        4
        0
        12
        1
        "VAE"
      ]
      [
        8
        4
        0
        15
        1
        "VAE"
      ]
      [
        9
        31
        0
        35
        1
        "VAE"
      ]
      [
        10
        9
        0
        23
        0
        "VIDEO"
      ]
      [
        11
        27
        0
        12
        3
        "IMAGE"
      ]
      [
        12
        23
        0
        24
        0
        "IMAGE"
      ]
      [
        13
        23
        0
        26
        0
        "IMAGE"
      ]
      [
        14
        23
        1
        37
        0
        "AUDIO"
      ]
      [
        15
        24
        0
        21
        0
        "IMAGE"
      ]
      [
        16
        21
        0
        12
        2
        "IMAGE"
      ]
      [
        17
        21
        0
        22
        0
        "IMAGE"
      ]
      [
        18
        22
        0
        12
        5
        "INT"
      ]
      [
        19
        22
        1
        12
        6
        "INT"
      ]
      [
        20
        19
        0
        18
        0
        "STRING"
      ]
      [
        21
        18
        0
        12
        4
        "STRING"
      ]
      [
        22
        18
        0
        20
        0
        "STRING"
      ]
      [
        23
        12
        0
        34
        1
        "CONDITIONING"
      ]
      [
        24
        12
        1
        14
        4
        "LATENT"
      ]
      [
        25
        13
        0
        14
        0
        "NOISE"
      ]
      [
        26
        32
        0
        14
        2
        "SAMPLER"
      ]
      [
        27
        33
        0
        14
        3
        "SIGMAS"
      ]
      [
        28
        34
        0
        14
        1
        "GUIDER"
      ]
      [
        29
        14
        0
        15
        0
        "LATENT"
      ]
      [
        30
        14
        0
        35
        0
        "LATENT"
      ]
      [
        34
        15
        0
        26
        1
        "IMAGE"
      ]
      [
        36
        35
        0
        37
        1
        "AUDIO"
      ]
      [
        37
        26
        0
        17
        0
        "IMAGE"
      ]
      [
        38
        37
        0
        17
        1
        "AUDIO"
      ]
    ];
  };
}
