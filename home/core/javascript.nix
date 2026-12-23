{ pkgs, ... }:
let
  releaseAgeDays = 3;
  releaseAgeMinutes = releaseAgeDays * 24 * 60;
  releaseAgeSeconds = releaseAgeMinutes * 60;
in
{
  # Node.jsは下の`programs.npm`が入れます。
  home.packages = with pkgs; [
    deno
    npm-check-updates
    prettier
    typescript
    yarn-berry
  ];

  # home-managerの`programs.pnpm`には設定を書くオプションがないため、
  # pnpmが読む`~/.config/pnpm/config.yaml`を直接生成します。
  xdg.configFile."pnpm/config.yaml".source = (pkgs.formats.yaml { }).generate "pnpm-config.yaml" {
    minimumReleaseAge = releaseAgeMinutes;
  };

  programs = {
    # 書き出される`~/.npmrc`はDenoにも効きます。
    # Denoは`$HOME`の`.npmrc`を読み、
    # Deno 2.8.0からは`min-release-age`にも従います。
    # [.npmrc configuration - Node and npm Compatibility](https://docs.deno.com/runtime/fundamentals/node/#.npmrc-configuration)
    # [Release v2.8.0 - denoland/deno](https://github.com/denoland/deno/releases/tag/v2.8.0)
    npm = {
      enable = true;
      settings.min-release-age = releaseAgeDays;
    };

    yarn = {
      enable = true;
      settings.npmMinimalAgeGate = releaseAgeMinutes;
    };

    bun = {
      enable = true;
      settings.install.minimumReleaseAge = releaseAgeSeconds;
    };
  };
}
