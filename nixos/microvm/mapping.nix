# microVMごとのIDの割り当てのオプションと、重複の検査。
# 実際の割り当ては、microVMを持つホストの`machine-mapping.nix`が書く。
# コンテナと共用するアドレスなどの割り当ては`nixos/isolate/machine-mapping.nix`が持っている。
{
  lib,
  config,
  localLib,
  ...
}:
{
  options = {
    /**
      vsock CIDは仮想マシンを識別するための32bit整数値で、
      以下の値が予約されています:

      - 0: ハイパーバイザ
      - 1: ループバック
      - 2: ホスト
      - 0xFFFFFFFF: VMADDR_CID_ANY

      cloud-hypervisorはvsock経由でsystemd-notifyが使えるため、
      ホストのsystemdがVM内のサービス起動完了を正確に検知できます。
    */
    microvmCid = lib.mkOption {
      type = lib.types.attrsOf (lib.types.ints.between 3 4294967294);
      default = { };
      description = "vsock CID assignments for microVMs (must be >= 3, unique per VM)";
    };
  };

  config = {
    assertions =
      let
        inherit (localLib.duplicates) findDuplicates formatDuplicates;

        cidEntries = lib.mapAttrsToList (name: value: { inherit name value; }) config.microvmCid;
        duplicateCidValues = findDuplicates (map (e: e.value) cidEntries);

        # 全てのmicroVMのNIC。
        # ホスト側のTAPの名前(`id`)とMACアドレスは、VMをまたいで重なってはいけない。
        vmInterfaces = lib.concatLists (
          lib.mapAttrsToList (
            vm: definition:
            map (interface: {
              inherit vm;
              inherit (interface) id mac;
            }) definition.config.config.microvm.interfaces
          ) config.microvm.vms
        );
        tapEntries = map (i: {
          name = i.vm;
          value = i.id;
        }) vmInterfaces;
        duplicateTapValues = findDuplicates (map (e: e.value) tapEntries);
        # Linuxのインタフェース名は15文字まで。
        # 超えると評価は通って、ホストでVMを起動する時にTAPの作成で初めて失敗する。
        longTapEntries = lib.filter (e: lib.stringLength e.value > 15) tapEntries;
        # ホスト側のアドレスは、VMの定義とは別に`systemd.network.networks`へ書く(`tap.nix`)。
        # 書き忘れたり名前が食い違ったりしても、VMは起動してホストと繋がらないだけになる。
        hasHostAddress6 =
          tap:
          lib.any (
            network:
            (network.matchConfig.Name or null) == tap
            && lib.any (address: lib.hasInfix ":" address.Address) network.addresses
          ) (lib.attrValues config.systemd.network.networks);
        unaddressedTapEntries = lib.filter (e: !hasHostAddress6 e.value) tapEntries;
        macEntries = map (i: {
          name = i.vm;
          value = i.mac;
        }) vmInterfaces;
        duplicateMacValues = findDuplicates (map (e: e.value) macEntries);
      in
      [
        {
          assertion = duplicateCidValues == [ ];
          message = "microvmCid values must be unique, but found duplicates: ${formatDuplicates toString cidEntries}";
        }
        {
          assertion = duplicateTapValues == [ ];
          message = "microVM TAP interface ids must be unique, but found duplicates: ${formatDuplicates lib.id tapEntries}";
        }
        {
          assertion = longTapEntries == [ ];
          message = "microVM TAP interface ids must be at most 15 characters, but found: ${
            lib.concatMapStringsSep ", " (e: "${e.value} (${e.name})") longTapEntries
          }";
        }
        {
          assertion = unaddressedTapEntries == [ ];
          message = "microVM TAP interfaces must have a host-side IPv6 address in systemd.network.networks, but it is missing for: ${
            lib.concatMapStringsSep ", " (e: "${e.value} (${e.name})") unaddressedTapEntries
          }";
        }
        {
          assertion = duplicateMacValues == [ ];
          message = "microVM MAC addresses must be unique, but found duplicates: ${formatDuplicates lib.id macEntries}";
        }
      ];
  };
}
