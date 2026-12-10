# ワークフローのノード矩形の重なり検出。
#
# ComfyUIのノードの`pos`はタイトルバー左上の座標で、
# `size`は本体のみの寸法なので、
# 表示上の矩形はタイトルバーの高さを足したものになる。
# ぴったり接していても視覚的に窮屈なので、
# 余白が`margin`未満のペアも重なり扱いにする。
{ lib }:
let
  self = rec {
    # LiteGraphのNODE_TITLE_HEIGHT。
    titleHeight = 30;
    # ノード間に最低限確保する余白。
    margin = 10;

    # `size`はワークフローを開いた直後の寸法でしかなく、
    # フロントエンドが中身に応じてノードを下へ広げることがある。
    # 広がった状態は保存されないので`size`からは分からず、
    # 実際に使い始めてから初めて下のノードと重なる。
    # そのため重なり検出では最初から広がる分も占有しているものとして扱い、
    # 下に別のノードを置けないようにする。

    # プレビューとして扱う画像や動画のソケットの型。
    mediaTypes = [
      "IMAGE"
      "VIDEO"
    ];
    # 画像や動画を入出力するノードか。
    # 入力のリンクを持たずに画像や動画を出力するノードは、
    # ファイルを読み込むノードなので読み込んだものをプレビューする。
    # 出力のリンクを持たずに画像や動画を受け取るノードは、
    # 保存や表示をする末端のノードなので結果をプレビューする。
    # ノード種別を列挙せずに構造から判定するのは、
    # 自作やカスタムノードの保存ノードを足した時に見込み漏れを起こさないため。
    isMediaNode =
      node:
      let
        inputs = node.inputs or [ ];
        outputs = node.outputs or [ ];
        isLinkedInput = input: (input.link or null) != null;
        isLinkedOutput = output: (output.links or null) != null && output.links != [ ];
        isMedia = socket: lib.elem socket.type mediaTypes;
        loadsMedia = !(lib.any isLinkedInput inputs) && lib.any isMedia outputs;
        showsMedia =
          !(lib.any isLinkedOutput outputs) && lib.any (input: isMedia input && isLinkedInput input) inputs;
      in
      loadsMedia || showsMedia;
    # 画像や動画のプレビューで下へ伸びる高さ。
    # プレビューはノード幅いっぱいに元のアスペクト比で描かれるので、
    # 縦長(2:3)の画像や動画を表示した場合の高さを見込む。
    previewHeight = node: if isMediaNode node then builtins.elemAt node.size 0 * 3 / 2 else 0;

    # プレビュー以外の理由で宣言した`size`より下へ広がるノード種別と、その追加分の高さ。
    growHeights = {
      # LoRA一覧の領域はフロントエンドが最小の高さを確保する。
      # LoRAを増やしても一覧の中がスクロールするだけでノードは伸びないが、
      # 確保される最小の高さは宣言した350より大きくなり得るため余裕を持たせる。
      "Lora Loader (LoraManager)" = 100;
    };
    growHeight = node: (growHeights.${node.type} or 0) + previewHeight node;

    # ノードが広がった後まで含めて表示上占有する矩形。
    # {id, label, x0, y0, x1, y1}を返す。
    nodeRect = node: rec {
      inherit (node) id;
      label = node.title or node.type;
      x0 = builtins.elemAt node.pos 0;
      y0 = builtins.elemAt node.pos 1;
      x1 = x0 + builtins.elemAt node.size 0;
      y1 = y0 + builtins.elemAt node.size 1 + titleHeight + growHeight node;
    };

    # ノードのリストから重なっているペア{a, b}のリストを返す。
    # aとbは`nodeRect`の矩形情報。
    overlappingNodePairs =
      nodes:
      let
        intersects =
          a: b: a.x0 < b.x1 + margin && b.x0 < a.x1 + margin && a.y0 < b.y1 + margin && b.y0 < a.y1 + margin;
        rects = map nodeRect nodes;
        n = builtins.length rects;
      in
      lib.concatMap (
        i:
        lib.concatMap (
          j:
          let
            a = builtins.elemAt rects i;
            b = builtins.elemAt rects j;
          in
          lib.optional (intersects a b) { inherit a b; }
        ) (lib.range (i + 1) (n - 1))
      ) (lib.range 0 (n - 1));
  };

  # 実装のテスト。全ての表明を通ると`true`になる。
  tests = {
    overlap =
      let
        overlap = self;
        validNodes = [
          {
            id = 1;
            type = "TestNode";
            pos = [
              0
              0
            ];
            size = [
              100
              100
            ];
          }
          {
            id = 2;
            type = "TestNode";
            pos = [
              200
              0
            ];
            size = [
              100
              100
            ];
          }
        ];
        overlappingNodes = map (
          node:
          if node.id == 2 then
            node
            // {
              pos = [
                50
                0
              ];
            }
          else
            node
        ) validNodes;
        # 上のノードの真下に、宣言サイズ基準ではちょうどmarginの余白を空けてノードを置いた配置。
        # 上のノードが実行時に下へ広がるなら、
        # 広がりを見込まなければ余白があるように見えてしまう。
        # `extraGap`は広がりの分として余白に足す高さ。
        belowNodes = upper: extraGap: [
          (
            {
              id = 1;
              pos = [
                0
                0
              ];
              size = [
                100
                100
              ];
            }
            // upper
          )
          {
            id = 2;
            type = "TestNode";
            pos = [
              0
              (100 + overlap.titleHeight + overlap.margin + extraGap)
            ];
            size = [
              100
              100
            ];
          }
        ];
        loraLoader = {
          type = "Lora Loader (LoraManager)";
        };
        # 入力のリンクを持たずに画像を出力する、読み込みのノード。
        mediaLoader = {
          type = "TestLoader";
          inputs = [ ];
          outputs = [
            {
              type = "IMAGE";
              links = [ 1 ];
            }
          ];
        };
        # 動画を受け取って出力のリンクを持たない、保存のノード。
        mediaSaver = {
          type = "TestSaver";
          inputs = [
            {
              type = "VIDEO";
              link = 1;
            }
          ];
          outputs = [ ];
        };
        # 画像を受け取って画像を次へ渡す、途中の処理のノード。
        # プレビューを表示しないので広がらない。
        mediaProcessor = {
          type = "TestProcessor";
          inputs = [
            {
              type = "IMAGE";
              link = 1;
            }
          ];
          outputs = [
            {
              type = "IMAGE";
              links = [ 2 ];
            }
          ];
        };
        # 画像の入力が未接続の末端のノード。
        # 表示するものが無いので広がらない。
        unlinkedMediaSink = {
          type = "TestSink";
          inputs = [
            {
              type = "IMAGE";
              link = null;
            }
          ];
          outputs = [ ];
        };
        # 幅100のノードに縦長(2:3)のプレビューを表示した時の高さ。
        previewHeight = 150;
        # ノード2をposへ動かした配置。境界値の検証に使う。
        moveSecondTo = pos: map (node: if node.id == 2 then node // { inherit pos; } else node) validNodes;
        # 横の余白がちょうどmarginの配置と、1px足りない配置。
        exactMarginNodes = moveSecondTo [
          (100 + overlap.margin)
          0
        ];
        underMarginNodes = moveSecondTo [
          (100 + overlap.margin - 1)
          0
        ];
        # 縦はタイトルバーの高さも占有に入る。
        verticalClearNodes = moveSecondTo [
          0
          (100 + overlap.titleHeight + overlap.margin)
        ];
        verticalTightNodes = moveSecondTo [
          0
          (100 + overlap.titleHeight + overlap.margin - 1)
        ];
      in
      assert lib.assertMsg (overlap.overlappingNodePairs validNodes == [ ]) "重なっていないノードを拒否しました";
      assert lib.assertMsg (overlap.overlappingNodePairs overlappingNodes != [ ]) "重なったノードを検出できませんでした";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes loraLoader 0) != [ ]
      ) "下へ広がるノード種別の真下のノードを検出できませんでした";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes loraLoader overlap.growHeights.${loraLoader.type}) == [ ]
      ) "下へ広がるノード種別の広がる分を空けた配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes mediaLoader 0) != [ ]
      ) "画像を読み込むノードの真下のノードを検出できませんでした";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes mediaLoader (previewHeight - 1)) != [ ]
      ) "画像を読み込むノードのプレビューの分に1px足りない配置を検出できませんでした";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes mediaLoader previewHeight) == [ ]
      ) "画像を読み込むノードのプレビューの分を空けた配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes mediaSaver 0) != [ ]
      ) "動画を保存するノードの真下のノードを検出できませんでした";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes mediaSaver previewHeight) == [ ]
      ) "動画を保存するノードのプレビューの分を空けた配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes mediaProcessor 0) == [ ]
      ) "画像を次へ渡すだけのノードの真下の配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs (belowNodes unlinkedMediaSink 0) == [ ]
      ) "画像の入力が未接続の末端のノードの真下の配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs exactMarginNodes == [ ]
      ) "横の余白がちょうどmarginの配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs underMarginNodes != [ ]
      ) "横の余白がmarginに足りない配置を検出できませんでした";
      assert lib.assertMsg (
        overlap.overlappingNodePairs verticalClearNodes == [ ]
      ) "縦の余白がちょうどmarginの配置を拒否しました";
      assert lib.assertMsg (
        overlap.overlappingNodePairs verticalTightNodes != [ ]
      ) "タイトルバーの高さの分だけ縦の余白が足りない配置を検出できませんでした";
      true;
  };
in
assert lib.all lib.id (lib.attrValues tests);
self
