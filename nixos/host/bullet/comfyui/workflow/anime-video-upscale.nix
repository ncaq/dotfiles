# アニメ動画をComfyUI本体のSeedVR2 7Bで4Kへアップスケールするワークフロー。
#
# 指定した出力長辺と元動画の比率から幅と高さを自動計算し、
# アップスケールの目標寸法として渡す。
# 幅と高さは偶数へ丸める。
# 出力の4:2:0は色差を縦横半分にするので偶数でなければならない。
#
# モデルは本体の`UNETLoader`と`VAELoader`で読み、
# VRAMへの載せ方は本体のメモリ管理に任せる。
# 拡散モデルは公式テンプレートと同じConvRot INT8版を使う。
#
# 長尺動画でもRAMを使い切らないよう、
# 自作の`SeedVR2StreamingVideoUpscaler`が動画をチャンク単位で読み、
# 本体のSeedVR2のノードへ順に通してから逐次書き出す。
# 中身は`pkgs/comfyui-ncaq-nodes/src/seedvr2_streaming.py`にある。
#
# 出力はSVT-AV1の10-bitロスレスの映像と、元動画の音声を持つWebM。
# SVT-AV1は4:2:0しか扱えないので、
# RGBからYUVへの変換と色差の間引きの後がロスレスになる。
# 音声はOpusかVorbisならそのままコピーし、
# それ以外は十分に高いビットレートのOpusへエンコードし直す。
# 字幕は引き継がない。
{ lib, ... }:
let
  name = "anime-video-upscale";
  inherit (import ./lib/builder.nix { inherit lib; })
    mkNode
    mkInput
    mkOutput
    mkAppInput
    mkAppInputWith
    mkWorkflow
    mkFilenamePrefix
    ;
in
{
  local.comfyui.workflows.${name} = mkWorkflow {
    app = {
      inputs = [
        (mkAppInput 1 "file")
        (mkAppInputWith 8 "value" {
          description = "アスペクト比を維持した出力動画の長辺";
        })
      ];
      outputs = [
        15
        16
        5
      ];
    };
    nodes = [
      # 動画を読み込むとプレビューがここより下へ展開されて伸びる。
      # その分の場所は`lib/overlap.nix`の`previewHeight`が見込んで空けさせている。
      (mkNode {
        id = 1;
        type = "LoadVideo";
        title = "アップスケールする動画";
        pos = [
          (-40)
          190
        ];
        size = [
          340
          310
        ];
        order = 1;
        outputs = [
          (mkOutput "VIDEO" "VIDEO" [
            1
            26
          ])
        ];
        widgets = [
          "example.mp4"
          "image"
        ];
      })
      (mkNode {
        id = 2;
        type = "GetVideoSize";
        title = "元動画の解像度";
        pos = [
          360
          700
        ];
        size = [
          240
          100
        ];
        order = 2;
        inputs = [ (mkInput "video" "VIDEO" 1) ];
        outputs = [
          (mkOutput "width" "INT" [
            12
            14
          ])
          (mkOutput "height" "INT" [
            13
            15
          ])
        ];
      })
      (mkNode {
        id = 3;
        type = "UNETLoader";
        title = "SeedVR2 7B INT8";
        pos = [
          360
          40
        ];
        size = [
          390
          110
        ];
        order = 8;
        outputs = [ (mkOutput "MODEL" "MODEL" [ 3 ]) ];
        widgets = [
          "seedvr2_7b_int8_convrot.safetensors"
          "default" # weight_dtype
        ];
      })
      (mkNode {
        id = 4;
        type = "VAELoader";
        title = "SeedVR2 VAE";
        pos = [
          360
          190
        ];
        size = [
          390
          80
        ];
        order = 9;
        outputs = [ (mkOutput "VAE" "VAE" [ 4 ]) ];
        widgets = [ "seedvr2_ema_vae_fp16.safetensors" ];
      })
      (mkNode {
        id = 5;
        type = "SeedVR2StreamingVideoUpscaler";
        title = "時間的一貫性を保ってアップスケールして保存";
        pos = [
          780
          40
        ];
        size = [
          420
          520
        ];
        order = 10;
        inputs = [
          (mkInput "video" "VIDEO" 26)
          (mkInput "model" "MODEL" 3)
          (mkInput "vae" "VAE" 4)
          (
            mkInput "output_width" "INT" 16
            // {
              widget = {
                name = "output_width";
              };
            }
          )
          (
            mkInput "output_height" "INT" 17
            // {
              widget = {
                name = "output_height";
              };
            }
          )
        ];
        widgets = [
          42
          "fixed"
          3840 # output_width(元動画の比率から上書きされる)
          2160 # output_height(元動画の比率から上書きされる)
          "lab" # color_correction
          49 # chunk_frames: 4n+1、一度にRAMへ読むフレーム数
          4 # chunk_overlap: チャンクの境界で重ねて混ぜるフレーム数
          0 # sampling_frames: 0なら空きVRAMから本体が決める
          1 # sampling_overlap: サンプリングの単位の間で重ねるlatentのフレーム数
          (mkFilenamePrefix name) # filename_prefix
          4 # preset: SVT-AV1のプリセット
        ];
      })
      (mkNode {
        id = 8;
        type = "PrimitiveInt";
        title = "出力長辺(アスペクト比は自動維持)";
        pos = [
          (-40)
          40
        ];
        size = [
          315
          106
        ];
        order = 0;
        outputs = [
          (mkOutput "INT" "INT" [
            7
            11
          ])
        ];
        widgets = [
          3840 # value
          "fixed" # control_after_generate
        ];
      })
      (mkNode {
        id = 11;
        type = "ComfyMathExpression";
        title = "出力幅を自動計算";
        pos = [
          360
          840
        ];
        size = [
          315
          180
        ];
        order = 4;
        inputs = [
          (mkInput "values.a" "FLOAT,INT,BOOLEAN" 12)
          (mkInput "values.b" "FLOAT,INT,BOOLEAN" 13)
          (mkInput "values.c" "FLOAT,INT,BOOLEAN" 7)
          (
            mkInput "values.d" "FLOAT,INT,BOOLEAN" null
            // {
              shape = 7;
            }
          )
        ];
        outputs = [
          (mkOutput "FLOAT" "FLOAT" [ ])
          (mkOutput "INT" "INT" [
            16
            18
          ])
          (mkOutput "BOOL" "BOOLEAN" [ ])
        ];
        widgets = [ "round(a * c / max(a, b) / 2) * 2" ];
      })
      (mkNode {
        id = 12;
        type = "ComfyMathExpression";
        title = "出力高さを自動計算";
        pos = [
          360
          1060
        ];
        size = [
          315
          180
        ];
        order = 5;
        inputs = [
          (mkInput "values.a" "FLOAT,INT,BOOLEAN" 14)
          (mkInput "values.b" "FLOAT,INT,BOOLEAN" 15)
          (mkInput "values.c" "FLOAT,INT,BOOLEAN" 11)
          (
            mkInput "values.d" "FLOAT,INT,BOOLEAN" null
            // {
              shape = 7;
            }
          )
        ];
        outputs = [
          (mkOutput "FLOAT" "FLOAT" [ ])
          (mkOutput "INT" "INT" [
            17
            19
          ])
          (mkOutput "BOOL" "BOOLEAN" [ ])
        ];
        widgets = [ "round(b * c / max(a, b) / 2) * 2" ];
      })
      # PreviewAnyは依存元の寸法計算が終わり次第UIへ結果を返す。
      # アップスケールも同じ計算結果へ依存するため、重い推論の開始前に確認できる。
      (mkNode {
        id = 15;
        type = "PreviewAny";
        title = "自動計算された出力幅";
        pos = [
          1020
          840
        ];
        size = [
          315
          130
        ];
        order = 6;
        inputs = [ (mkInput "source" "*" 18) ];
        outputs = [ (mkOutput "STRING" "STRING" [ ]) ];
      })
      (mkNode {
        id = 16;
        type = "PreviewAny";
        title = "自動計算された出力高さ";
        pos = [
          1020
          1060
        ];
        size = [
          315
          130
        ];
        order = 7;
        inputs = [ (mkInput "source" "*" 19) ];
        outputs = [ (mkOutput "STRING" "STRING" [ ]) ];
      })
      (mkNode {
        id = 10;
        type = "Note";
        pos = [
          780
          610
        ];
        size = [
          555
          180
        ];
        order = 11;
        widgets = [
          "出力はSVT-AV1 10-bit 4:2:0 losslessのWebM。元動画の音声はOpusかVorbisならそのまま、それ以外は高ビットレートのOpusにして入れる。字幕やチャプターも引き継ぐ時は再muxする例:\n\nffmpeg -i upscaled.webm -i original.mkv -map 0 -map 1:s? -map_metadata 1 -map_chapters 1 -c copy remuxed.mkv"
        ];
      })
    ];
    links = [
      [
        1
        1
        0
        2
        0
        "VIDEO"
      ]
      [
        26
        1
        0
        5
        0
        "VIDEO"
      ]
      [
        3
        3
        0
        5
        1
        "MODEL"
      ]
      [
        4
        4
        0
        5
        2
        "VAE"
      ]
      [
        7
        8
        0
        11
        2
        "INT"
      ]
      [
        11
        8
        0
        12
        2
        "INT"
      ]
      [
        12
        2
        0
        11
        0
        "INT"
      ]
      [
        13
        2
        1
        11
        1
        "INT"
      ]
      [
        14
        2
        0
        12
        0
        "INT"
      ]
      [
        15
        2
        1
        12
        1
        "INT"
      ]
      [
        16
        11
        1
        5
        3
        "INT"
      ]
      [
        17
        12
        1
        5
        4
        "INT"
      ]
      [
        18
        11
        1
        15
        0
        "INT"
      ]
      [
        19
        12
        1
        16
        0
        "INT"
      ]
    ];
  };
}
