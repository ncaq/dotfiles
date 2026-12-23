# `clientUnits`に入れたユニットより前にagentを起動する順序を、
# `module.nix`がagentのユニットへ付けることを確かめる。
#
# `clientUnits`のユニットを起動するとagentが引き込まれて先に起動することは、
# `nixos-test.nix`が実際のユニットを動かして見ている。
{ lib, localLib }:
let
  stub = {
    options = {
      # `module.nix`が入れる設定を受けるだけ。
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
      users = lib.mkOption {
        type = lib.types.anything;
        default = { };
      };
      environment = lib.mkOption {
        type = lib.types.anything;
        default = { };
      };
      systemd = lib.mkOption {
        type = lib.types.submodule {
          freeformType = lib.types.attrsOf lib.types.anything;
          options.services = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule {
                freeformType = lib.types.attrsOf lib.types.anything;
                options = {
                  before = lib.mkOption {
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                  };
                  preStart = lib.mkOption {
                    type = lib.types.lines;
                    default = "";
                  };
                };
              }
            );
            default = { };
          };
        };
        default = { };
      };
    };
    # `before`はパッケージに依らないので、中身は見ない。
    config._module.args.pkgs = { };
  };

  valid = "0123456789ABCDEF0123456789ABCDEF01234567";

  clientUnits = [
    "first-client.service"
    "second-client.service"
  ];

  evaluated =
    (lib.evalModules {
      specialArgs = { inherit (localLib) hardening; };
      modules = [
        ./module.nix
        stub
        {
          services.gpg-vault = {
            enable = true;
            fingerprint = valid;
            sshKeygrips = [ valid ];
            inherit clientUnits;
          };
        }
      ];
    }).config;

  agentBefore = evaluated.systemd.services.gpg-vault-agent.before;
in
assert lib.assertMsg (lib.all (
  unit: lib.elem unit agentBefore
) clientUnits) "agentが`clientUnits`のユニットより前に起動する順序になっていません: ${builtins.toJSON agentBefore}";
true
