# ComfyUIのカスタムノードを宣言的に導入する。
#
# `nodes`の属性名が`custom_nodes/`配下のディレクトリ名になり、
# サービスの起動のたびにNix storeへのシンボリックリンクとして張り直される。
# nixpkgsの`services.comfyui`にはカスタムノードを置く仕組みが無いので、
# ここでユニットの`preStart`に足している。
#
# ノードそのものは`pkgs/comfyui-*`にあり、
# ここではどれをどのディレクトリ名で置くのかだけを決める。
#
# nixpkgsのComfyUIのPython環境は、本体の依存しか持たない。
# ノードが使うPythonの依存は、各パッケージが`passthru.pythonDependencies`として出していて、
# ここでまとめて`services.comfyui.extraPackages`へ渡す。
#
# `nodes`から外したノードのリンクは、次の起動で消える。
# 張り直す前に、Nix storeを指すリンクを全て消すためである。
# リンクではないディレクトリには触らないので、手で置いたノードは残る。
# `nodes`と同じ名前のディレクトリを手で置くと、リンクを張れずにサービスの起動が失敗する。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  container = config.containers.comfyui.config;
  inherit (container.services) comfyui;
  customNodesDir = "${comfyui.dataDir}/custom_nodes";
  autocompletePlus = pkgs.comfyui-autocomplete-plus.override {
    dataDir = "${comfyui.dataDir}/autocomplete-plus";
    # nixpkgsのモジュールはユーザとグループを選ばせないので、ユニットに書かれたものを読む。
    user = container.systemd.services.comfyui.serviceConfig.User;
    group = container.systemd.services.comfyui.serviceConfig.Group;
  };
  nodes = {
    "ComfyUI-Ncaq-Nodes" = pkgs.comfyui-ncaq-nodes;
    # Civitaiにはpickle形式(.pt/.ckpt)のモデルもあり読み込み時の任意コード実行が懸念されるが、
    # ComfyUI本体は非safetensorsも`torch.load(weights_only=True)`固定で読むことと、
    # そもそも外部取得物の実行を想定したコンテナ隔離があることから受容する。
    "ComfyUI-Lora-Manager" = pkgs.comfyui-lora-manager;
    "ComfyUI-Impact-Pack" = pkgs.comfyui-impact-pack;
    "ComfyUI-Impact-Subpack" = pkgs.comfyui-impact-subpack;
    "ComfyUI-Autocomplete-Plus" = autocompletePlus;
  };
in
{
  containers.comfyui.config = {
    services.comfyui.extraPackages =
      pythonPkgs:
      lib.concatMap (node: (node.pythonDependencies or (_: [ ])) pythonPkgs) (lib.attrValues nodes);
    # nixpkgsのモジュールの`preStart`が`custom_nodes/`を用意した後に動かす。
    # `ln`に`-T`を付けて、同じ名前のディレクトリがあった時にその中へリンクを作らせない。
    systemd.services.comfyui.preStart = lib.mkAfter ''
      find ${lib.escapeShellArg customNodesDir} -mindepth 1 -maxdepth 1 \
        -type l -lname ${lib.escapeShellArg "${builtins.storeDir}/*"} -delete
      ${lib.concatStrings (
        lib.mapAttrsToList (name: node: ''
          ln -sT ${lib.escapeShellArg node} ${lib.escapeShellArg "${customNodesDir}/${name}"}
        '') nodes
      )}
    '';
  };
  # ComfyUI-Autocomplete-PlusがタグCSVをダウンロードする先。
  systemd.tmpfiles.rules = autocompletePlus.tmpfilesRules;
}
