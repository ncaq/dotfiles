# ワークフロー全体の大きさを無駄に広げている隙間の検出。
#
# ワークフローが広がると見づらいので、
# 全体の端から端までの大きさはなるべく小さくする。
# 全ノードの占有矩形をx軸へ射影した時に、
# どのノードも掛からない帯が`maxGap`より広ければ、
# その帯より右のノードをまとめて左へ詰めても、
# ノードは重ならず、リンクの向きも変わらないまま全体の幅を縮められる。
# y軸についても同じことが言えるので、
# 両方の軸でそのような帯を検出する。
#
# 占有矩形は`lib/overlap.nix`と同じく、
# 実行時に下へ広がる分まで含める。
# 広がる分を空けるのは全体を小さくすることより優先するので、
# その分は隙間として数えない。
{ lib }:
let
  overlap = import ./overlap.nix { inherit lib; };
  self = rec {
    # 列や行の間に空けてよい最大の幅。
    # 列の間にはリンクを通す隙間が要るので、
    # これまでのワークフローが列の間に空けている幅に合わせる。
    maxGap = 80;

    # 区間{start, end}のリストを1本の軸に並べた時に、
    # どの区間も掛からない部分のうち`maxGap`より広いものを{start, end}のリストで返す。
    wideGaps =
      intervals:
      let
        sorted = lib.sort (a: b: a.start < b.start) intervals;
        step = acc: interval: {
          end = lib.max acc.end interval.end;
          gaps =
            acc.gaps
            ++ lib.optional (maxGap < interval.start - acc.end) {
              start = acc.end;
              end = interval.start;
            };
        };
      in
      if sorted == [ ] then
        [ ]
      else
        (lib.foldl' step {
          inherit (lib.head sorted) end;
          gaps = [ ];
        } (lib.tail sorted)).gaps;

    # 全体を無駄に広げている隙間のメッセージのリストを返す。
    # 問題がなければ空リスト。
    compactErrors =
      workflow:
      let
        rects = map overlap.nodeRect workflow.nodes;
        describe =
          axis: gap:
          "  ${axis}=${toString gap.start}から${toString gap.end}までの${toString (gap.end - gap.start)}pxにノードがありません";
        horizontalGaps = wideGaps (
          map (rect: {
            start = rect.x0;
            end = rect.x1;
          }) rects
        );
        verticalGaps = wideGaps (
          map (rect: {
            start = rect.y0;
            end = rect.y1;
          }) rects
        );
      in
      map (describe "x") horizontalGaps ++ map (describe "y") verticalGaps;
  };

  # 実装のテスト。全ての表明を通ると`true`になる。
  tests = {
    compact =
      let
        compact = self;
        mkTestNode = id: x: y: {
          inherit id;
          type = "TestNode";
          pos = [
            x
            y
          ];
          size = [
            100
            100
          ];
        };
        mkWorkflow = nodes: { inherit nodes; };
        # 横の隙間がちょうど`maxGap`の配置と、1px広い配置。
        exactGapWorkflow = mkWorkflow [
          (mkTestNode 1 0 0)
          (mkTestNode 2 (100 + compact.maxGap) 0)
        ];
        wideGapWorkflow = mkWorkflow [
          (mkTestNode 1 0 0)
          (mkTestNode 2 (100 + compact.maxGap + 1) 0)
        ];
        # 縦の隙間はタイトルバーの高さの後から数える。
        exactVerticalGapWorkflow = mkWorkflow [
          (mkTestNode 1 0 0)
          (mkTestNode 2 0 (100 + overlap.titleHeight + compact.maxGap))
        ];
        wideVerticalGapWorkflow = mkWorkflow [
          (mkTestNode 1 0 0)
          (mkTestNode 2 0 (100 + overlap.titleHeight + compact.maxGap + 1))
        ];
        # 1と3の間は広く空いているが、
        # 2が間に掛かっているので詰められる帯は無い。
        bridgedWorkflow = mkWorkflow [
          (mkTestNode 1 0 0)
          (mkTestNode 2 (100 + compact.maxGap) 200)
          (mkTestNode 3 (2 * (100 + compact.maxGap)) 0)
        ];
        # 右端が一番遠いノードより先に、より左で終わるノードが並んでも、
        # 隙間は一番遠い右端から数える。
        nestedWorkflow = mkWorkflow [
          (
            mkTestNode 1 0 0
            // {
              size = [
                500
                100
              ];
            }
          )
          (mkTestNode 2 100 200)
          (mkTestNode 3 (500 + compact.maxGap) 0)
        ];
        # 画像を読み込むノードがプレビューで下へ伸びる分は隙間に数えない。
        mediaLoader = mkTestNode 1 0 0 // {
          inputs = [ ];
          outputs = [
            {
              type = "IMAGE";
              links = [ 1 ];
            }
          ];
        };
        belowMediaWorkflow = mkWorkflow [
          mediaLoader
          (mkTestNode 2 0 (100 + overlap.titleHeight + overlap.previewHeight mediaLoader + compact.maxGap))
        ];
      in
      assert lib.assertMsg (compact.compactErrors (mkWorkflow [ ]) == [ ]) "ノードの無いワークフローを拒否しました";
      assert lib.assertMsg (compact.compactErrors exactGapWorkflow == [ ]) "横の隙間がちょうどmaxGapの配置を拒否しました";
      assert lib.assertMsg (compact.compactErrors wideGapWorkflow != [ ]) "横の隙間がmaxGapより広い配置を検出できませんでした";
      assert lib.assertMsg (
        compact.compactErrors exactVerticalGapWorkflow == [ ]
      ) "縦の隙間がちょうどmaxGapの配置を拒否しました";
      assert lib.assertMsg (
        compact.compactErrors wideVerticalGapWorkflow != [ ]
      ) "縦の隙間がmaxGapより広い配置を検出できませんでした";
      assert lib.assertMsg (compact.compactErrors bridgedWorkflow == [ ]) "間に掛かるノードがあって詰められない配置を拒否しました";
      assert lib.assertMsg (compact.compactErrors nestedWorkflow == [ ]) "内側に収まるノードの右端から隙間を数えました";
      assert lib.assertMsg (compact.compactErrors belowMediaWorkflow == [ ]) "プレビューで下へ伸びる分を隙間に数えました";
      true;
  };
in
assert lib.all lib.id (lib.attrValues tests);
self
