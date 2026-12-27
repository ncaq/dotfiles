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
    #
    # `ipv4`を有効にしているマシンには、
    # IPv4でしか繋がらないインターネットの宛先へ出る用事があります。
    # その宛先を横に書いておきます。
    machineAddresses = {
      forgejo = {
        host6 = "fdf2:a855:5a3f:100::10";
        guest6 = "fdf2:a855:5a3f:100::11";
        # ミラーの取得元やwebhookの送信先のgithub.com。
        ipv4 = true;
      };
      # `fdf2:a855:5a3f:100::20`と`::21`は、
      # bulletと共通の`nixos/ollama/container.nix`がollamaへ割り当てています。
      mcp-nixos = {
        host6 = "fdf2:a855:5a3f:100::30";
        guest6 = "fdf2:a855:5a3f:100::31";
        # nixpkgsのコミットを引くapi.github.com。
        ipv4 = true;
      };
      github-runner-dotfiles-x64 = {
        host6 = "fdf2:a855:5a3f:100::40";
        guest6 = "fdf2:a855:5a3f:100::41";
        # github.comそのもの。
        ipv4 = true;
      };
      garage = {
        host6 = "fdf2:a855:5a3f:100::60";
        guest6 = "fdf2:a855:5a3f:100::61";
      };
      niks3-public = {
        host6 = "fdf2:a855:5a3f:100::70";
        guest6 = "fdf2:a855:5a3f:100::71";
        # GitHub ActionsのOIDCのissuerのtoken.actions.githubusercontent.com。
        ipv4 = true;
      };
      niks3-private = {
        host6 = "fdf2:a855:5a3f:100::80";
        guest6 = "fdf2:a855:5a3f:100::81";
        # GitHub ActionsのOIDCのissuerのtoken.actions.githubusercontent.com。
        ipv4 = true;
      };
      open-webui = {
        host6 = "fdf2:a855:5a3f:100::90";
        guest6 = "fdf2:a855:5a3f:100::91";
        # web検索で開く任意のページ。
        ipv4 = true;
      };
      samba = {
        host6 = "fdf2:a855:5a3f:100::110";
        guest6 = "fdf2:a855:5a3f:100::111";
      };
      stalwart-mcp = {
        host6 = "fdf2:a855:5a3f:100::120";
        guest6 = "fdf2:a855:5a3f:100::121";
        # JMAPの接続先のmail.thundermail.com。
        ipv4 = true;
      };
      ynspise = {
        host6 = "fdf2:a855:5a3f:100::130";
        guest6 = "fdf2:a855:5a3f:100::131";
        # 作業で取得するリポジトリのあるgithub.com。
        ipv4 = true;
      };
      hass = {
        host6 = "fdf2:a855:5a3f:100::140";
        guest6 = "fdf2:a855:5a3f:100::141";
        # 天気予報のapi.met.noと、SwitchBotのクラウドのapi.switch-bot.com。
        ipv4 = true;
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
    };
  };
}
