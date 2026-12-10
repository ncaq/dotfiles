# ワークフローの処理の流れの向きの検証。
#
# ユーザの入力を左に置いて、
# 処理を右へ流して、
# 右側で出力する配置にすると、
# 左から右へ読むだけで処理の流れを追える。
# 入力欄は横に並べてもよいので、
# 入力のノードが一番左の列に揃っていることまでは求めず、
# 以下だけを確かめる。
#
# - リンクが接続先で左へ戻らない
# - App Modeの出力のノードより右から始まるノードが無い
#
# 縦に積んだ列の中で上から下へ繋ぐことはあるので、
# 接続先が同じ位置から始まる列にあるのは許す。
{ lib }:
let
  # 処理の流れの向きに関する問題のメッセージのリストを返す。
  # 問題がなければ空リスト。
  flowErrors =
    workflow:
    let
      findNode = id: lib.findFirst (node: node.id == id) null workflow.nodes;
      label = node: node.title or node.type;
      describe = node: "${toString node.id}(${label node})";
      left = node: builtins.elemAt node.pos 0;

      # 接続先が接続元より左から始まるリンクを検出する。
      leftwardErrors = lib.concatMap (
        link:
        let
          sourceNode = findNode (builtins.elemAt link 1);
          targetNode = findNode (builtins.elemAt link 3);
        in
        lib.optional (
          sourceNode != null && targetNode != null && left targetNode < left sourceNode
        ) "  ノード${describe sourceNode}から左にあるノード${describe targetNode}へリンクが戻っています"
      ) workflow.links;

      # App Modeの出力のノードより右から始まる、出力以外のノードを検出する。
      outputIds = workflow.extra.linearData.outputs or [ ];
      outputErrors = lib.concatMap (
        outputId:
        let
          outputNode = findNode outputId;
        in
        lib.optionals (outputNode != null) (
          map (node: "  出力のノード${describe outputNode}より右にノード${describe node}があります") (
            lib.filter (node: !(lib.elem node.id outputIds) && left outputNode < left node) workflow.nodes
          )
        )
      ) outputIds;
    in
    leftwardErrors ++ outputErrors;

  # 以下は末尾の`assert`のための入力。
  mkTestNode = id: x: y: {
    inherit id;
    type = "TestNode";
    pos = [
      x
      y
    ];
  };
  mkTestLink = id: source: target: [
    id
    source
    0
    target
    0
    "TEST"
  ];
  # 入力1と2から処理3を通って出力4へ右に流れる配置。
  # 入力2は入力1の右に横に並べている。
  # 処理3は入力2と同じ位置から始まる列の下に積んでいる。
  validWorkflow = {
    nodes = [
      (mkTestNode 1 0 0)
      (mkTestNode 2 200 0)
      (mkTestNode 3 200 200)
      (mkTestNode 4 400 0)
    ];
    links = [
      (mkTestLink 1 1 3)
      (mkTestLink 2 2 3)
      (mkTestLink 3 3 4)
    ];
    extra.linearData.outputs = [ 4 ];
  };
  moveNode =
    id: x: y: workflow:
    workflow
    // {
      nodes = map (node: if node.id == id then mkTestNode id x y else node) workflow.nodes;
    };
  # 処理3を入力2より左へ動かして、入力2からのリンクが左へ戻る配置。
  leftwardWorkflow = moveNode 3 100 200 validWorkflow;
  # リンクの無いノードを出力4より右に置いた配置。
  beyondOutputWorkflow = validWorkflow // {
    nodes = validWorkflow.nodes ++ [ (mkTestNode 5 600 0) ];
  };
  # 出力が複数あり、その間に出力以外のノードが無い配置。
  multipleOutputsWorkflow = validWorkflow // {
    nodes = validWorkflow.nodes ++ [ (mkTestNode 5 600 0) ];
    links = validWorkflow.links ++ [ (mkTestLink 4 3 5) ];
    extra.linearData.outputs = [
      4
      5
    ];
  };
in
assert lib.assertMsg (flowErrors validWorkflow == [ ]) "左から右へ流れる配置を拒否しました";
assert lib.assertMsg (flowErrors leftwardWorkflow != [ ]) "左へ戻るリンクを検出できませんでした";
assert lib.assertMsg (flowErrors beyondOutputWorkflow != [ ]) "出力より右にあるノードを検出できませんでした";
assert lib.assertMsg (flowErrors multipleOutputsWorkflow == [ ]) "出力のノード同士の左右の並びを拒否しました";
{
  inherit flowErrors;
}
