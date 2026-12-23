# 全てのmicroVMの中の`pkgs`を、ホストの`pkgs`と同じインスタンスにします。
#
# microvm.nixは既定でホストの`pkgs`をmicroVMへ渡しますが、
# ゲスト用のモジュールが`stratovirt`からgtk3を外すoverlayを`nixpkgs.overlays`へ無条件に足します。
# overlayが1つでもあるとNixOSは`pkgs.appendOverlays`で新しいnixpkgsのインスタンスを作るので、
# microVMごとにパッケージのderivationを評価し直すことになります。
# それで困る理由は、コンテナの分の`nixos/container/template.nix`に書いています。
#
# ここのmicroVMのハイパーバイザは全てcloud-hypervisorで`stratovirt`を使わないので、
# overlayを空にして同じインスタンスのまま使わせます。
#
# 上流がoverlayを`stratovirt`の時だけ足すようになれば、このファイルは要らなくなります。
# https://github.com/ncaq/dotfiles/issues/1759
{ lib, config, ... }:
let
  stratovirtVms = lib.attrNames (
    lib.filterAttrs (_: vm: vm.config.config.microvm.hypervisor == "stratovirt") config.microvm.vms
  );
in
{
  config.assertions = [
    {
      assertion = stratovirtVms == [ ];
      message = ''
        ハイパーバイザが`stratovirt`のmicroVMがあります: ${lib.concatStringsSep ", " stratovirtVms}
        `nixos/microvm/pkgs.nix`がmicrovm.nixの`stratovirt`用のoverlayを消しているので、見直してください。
      '';
    }
  ];

  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        # `mkForce`なので、microVMの中で足したoverlayも消えます。
        # microVMにoverlayが必要になったら、ここを見直してください。
        config.config.nixpkgs.overlays = lib.mkForce [ ];
      }
    );
  };
}
