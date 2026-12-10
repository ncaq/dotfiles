# 宣言された全ワークフローの構造とレイアウトを評価時に検証する。
#
# 存在しないノードへのリンクやノードの重なり、
# ノードIDやリンクIDの重複、
# 実行順(`order`)の重複や依存への逆行はUIで開くまで気付きにくく、
# ノードを追加するたびに手動検証が漏れて何度も再発したため、
# NixOSのassertionsで機械的に検出する。
# ノードの配置の決まりのうち、
# 処理の流れの向きや全体の大きさのように機械的に判定できるものもここで検証する。
# `local.comfyui.workflows`を横断して検証するので、
# ワークフローを追加するだけで自動的に検証対象になる。
#
# 検証に使う`lib/`の関数自体のテストは、それぞれのファイルの末尾の`assert`にある。
{ config, lib, ... }:
let
  compact = import ./lib/compact.nix { inherit lib; };
  duplicate = import ./lib/duplicate.nix { inherit lib; };
  flow = import ./lib/flow.nix { inherit lib; };
  link = import ./lib/link.nix { inherit lib; };
  order = import ./lib/order.nix { inherit lib; };
  overlap = import ./lib/overlap.nix { inherit lib; };
  widget = import ./lib/widget.nix { inherit lib; };
  describeOverlap =
    pair: "  ${toString pair.a.id}(${pair.a.label}) と ${toString pair.b.id}(${pair.b.label})";
  modelNames = lib.flatten (
    lib.mapAttrsToList (
      category:
      lib.mapAttrsToList (
        name: _:
        let
          categoryParts = lib.splitString "/" category;
        in
        [ name ]
        ++ lib.optional (
          1 < lib.length categoryParts
        ) "${lib.concatStringsSep "/" (lib.tail categoryParts)}/${name}"
      )
    ) config.local.comfyui.models
  );
in
{
  config.assertions = lib.concatLists (
    lib.mapAttrsToList (
      name: workflow:
      let
        duplicateIdErrors = duplicate.duplicateIdErrors workflow;
        linkErrors = link.invalidReferences workflow;
        orderErrors = order.orderErrors workflow;
        overlappingNodePairs = overlap.overlappingNodePairs workflow.nodes;
        flowErrors = flow.flowErrors workflow;
        compactErrors = compact.compactErrors workflow;
        appInputWidgetErrors = widget.appInputWidgetErrors workflow;
        nodeIds = map (node: node.id) workflow.nodes;
        appInputs = workflow.extra.linearData.inputs or [ ];
        appOutputs = workflow.extra.linearData.outputs or [ ];
        invalidAppInputIds = lib.filter (id: !(lib.elem id nodeIds)) (map lib.head appInputs);
        invalidAppOutputIds = lib.filter (id: !(lib.elem id nodeIds)) appOutputs;
        referencedModels = lib.unique (
          lib.concatMap (
            node:
            lib.filter (
              widget: builtins.isString widget && builtins.match ".*\\.(safetensors|pt)" widget != null
            ) (node.widgets_values or [ ])
          ) workflow.nodes
        );
        missingModels = lib.filter (model: !(lib.elem model modelNames)) referencedModels;
      in
      [
        {
          assertion = duplicateIdErrors == [ ];
          message = ''
            ComfyUIワークフロー${name}で以下のIDが重複しています:
            ${lib.concatStringsSep "\n" duplicateIdErrors}
          '';
        }
        {
          assertion = linkErrors == [ ];
          message = ''
            ComfyUIワークフロー${name}で以下のリンク参照が不整合です:
            ${lib.concatStringsSep "\n" linkErrors}
          '';
        }
        {
          assertion = orderErrors == [ ];
          message = ''
            ComfyUIワークフロー${name}で以下のノード実行順が不整合です:
            ${lib.concatStringsSep "\n" orderErrors}
          '';
        }
        {
          assertion = overlappingNodePairs == [ ];
          message = ''
            ComfyUIワークフロー${name}で以下のノードが重なっています(余白${toString overlap.margin}px未満と、プレビューなどで下へ伸びる分を含む):
            ${lib.concatMapStringsSep "\n" describeOverlap overlappingNodePairs}
          '';
        }
        {
          assertion = flowErrors == [ ];
          message = ''
            ComfyUIワークフロー${name}で処理が左から右へ流れていません:
            ${lib.concatStringsSep "\n" flowErrors}
          '';
        }
        {
          assertion = compactErrors == [ ];
          message = ''
            ComfyUIワークフロー${name}にノードの無い${toString compact.maxGap}pxより広い帯があり、全体を詰められます:
            ${lib.concatStringsSep "\n" compactErrors}
          '';
        }
        {
          assertion = invalidAppInputIds == [ ];
          message = "ComfyUIワークフロー${name}のApp Mode入力が存在しないノードを参照しています: ${toString invalidAppInputIds}";
        }
        {
          assertion = appInputWidgetErrors == [ ];
          message = ''
            ComfyUIワークフロー${name}のApp Mode入力が以下のウィジェットを指せません:
            ${lib.concatStringsSep "\n" appInputWidgetErrors}
          '';
        }
        {
          assertion = invalidAppOutputIds == [ ];
          message = "ComfyUIワークフロー${name}のApp Mode出力が存在しないノードを参照しています: ${toString invalidAppOutputIds}";
        }
        {
          assertion = missingModels == [ ];
          message = "ComfyUIワークフロー${name}が未宣言のモデルを参照しています: ${toString missingModels}";
        }
      ]
    ) config.local.comfyui.workflows
  );
}
