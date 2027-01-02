# seminarのコンテナとmicroVMへの、アドレスとIDの割り当て。
# オプションと重複の検査は、
# コンテナと共用するものは`nixos/isolate/machine-mapping.nix`が、
# microVMだけのものは`nixos/microvm/mapping.nix`が持っている。
{
  config = {
    microvmCid = {
      mcp-nixos = 3;
    };

    # IPアドレスが剥き出しで並ぶので、重要度ではなくIPアドレスでソートします。
    machineAddresses = {
      forgejo = {
        host6 = "fdf2:a855:5a3f:100::10";
        guest6 = "fdf2:a855:5a3f:100::11";
      };
      # `fdf2:a855:5a3f:100::20`と`::21`は、
      # bulletと共通の`nixos/ollama/container.nix`がollamaへ割り当てています。
      mcp-nixos = {
        host6 = "fdf2:a855:5a3f:100::30";
        guest6 = "fdf2:a855:5a3f:100::31";
      };
      github-runner-dotfiles-x64 = {
        host6 = "fdf2:a855:5a3f:100::40";
        guest6 = "fdf2:a855:5a3f:100::41";
      };
      garage = {
        host6 = "fdf2:a855:5a3f:100::60";
        guest6 = "fdf2:a855:5a3f:100::61";
      };
      niks3-public = {
        host6 = "fdf2:a855:5a3f:100::70";
        guest6 = "fdf2:a855:5a3f:100::71";
      };
      niks3-private = {
        host6 = "fdf2:a855:5a3f:100::80";
        guest6 = "fdf2:a855:5a3f:100::81";
      };
      open-webui = {
        host6 = "fdf2:a855:5a3f:100::90";
        guest6 = "fdf2:a855:5a3f:100::91";
      };
      samba = {
        host6 = "fdf2:a855:5a3f:100::110";
        guest6 = "fdf2:a855:5a3f:100::111";
      };
      stalwart-mcp = {
        host6 = "fdf2:a855:5a3f:100::120";
        guest6 = "fdf2:a855:5a3f:100::121";
      };
      ynspise = {
        host6 = "fdf2:a855:5a3f:100::130";
        guest6 = "fdf2:a855:5a3f:100::131";
      };
      hass = {
        host6 = "fdf2:a855:5a3f:100::140";
        guest6 = "fdf2:a855:5a3f:100::141";
      };
      faster-whisper = {
        host6 = "fdf2:a855:5a3f:100::150";
        guest6 = "fdf2:a855:5a3f:100::151";
      };
      embedding = {
        host6 = "fdf2:a855:5a3f:100::160";
        guest6 = "fdf2:a855:5a3f:100::161";
      };
      irodori = {
        host6 = "fdf2:a855:5a3f:100::170";
        guest6 = "fdf2:a855:5a3f:100::171";
      };
    };

    # ユーザはより汎用的なものを前に配置してソートします。
    # ollamaのIDは、bulletと共通の`nixos/ollama/container.nix`が割り当てています。
    serviceUser = {
      healthcheck = {
        uid = 976;
        gid = 976;
      };
      postgres = {
        # NixOSのデフォルトUID/GID(nixos/modules/misc/ids.nix)
        uid = 71;
        gid = 71;
      };
      garage = {
        uid = 979;
        gid = 979;
      };
      niks3-public = {
        uid = 978;
        gid = 978;
      };
      niks3-private = {
        uid = 977;
        gid = 977;
      };
      forgejo = {
        uid = 991;
        gid = 986;
      };
      open-webui = {
        uid = 502;
        gid = 502;
      };
      hass = {
        # NixOSのデフォルトUID/GID(nixos/modules/misc/ids.nix)
        uid = 286;
        gid = 286;
      };
      ynspise = {
        # 中のユーザは`nixos/host/ynspise/postgresql.nix`が同じIDで宣言しています。
        uid = 503;
        gid = 503;
      };
    };
  };
}
