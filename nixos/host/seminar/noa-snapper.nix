{
  services.snapper = {
    configs = {
      noa = {
        SUBVOLUME = "/mnt/noa";

        TIMELINE_CREATE = true;
        TIMELINE_CLEANUP = true;

        # rootの設定(`nixos/kernel/snapper.nix`)と同じ値にする。理由もそちらに書いている。
        TIMELINE_LIMIT_HOURLY = "2-10";
        TIMELINE_LIMIT_DAILY = "2-10";
        TIMELINE_LIMIT_MONTHLY = "2-10";
        TIMELINE_LIMIT_YEARLY = "2-10";
        FREE_LIMIT = "0.2";
      };
    };
  };
}
