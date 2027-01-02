{ pkgs, ... }:
let
  releaseAgeDays = 3;
  isoDuration = "P${toString releaseAgeDays}D";
in
{
  programs = {
    poetry = {
      enable = true;
      settings.solver.min-release-age = releaseAgeDays;
    };
    # uvの`exclude-newer`は、
    # RFC 3339、ISO 8601、フレンドリーな期間文字列(`"3 days"`)を受け付けます。
    uv = {
      enable = true;
      settings.exclude-newer = isoDuration;
    };
  };

  # pipの`uploaded-prior-to`は、相対の期間をISO 8601の`P<日数>D`の形でしか受け付けません。
  # pipenvやpipxは内部でpipを呼ぶため、
  # これらを経由したインストールにもpipの設定が及びます。
  # pipenvの`cool-down-period`は`Pipfile`内でのみ設定可能で、
  # ユーザグローバル設定の手段が公式には存在しないので、
  # pipenv経由の防御はpipの設定に依存する形になります。
  xdg.configFile."pip/pip.conf".text = ''
    [install]
    uploaded-prior-to = ${isoDuration}
  '';

  home.packages = with pkgs; [
    python3
    ruff
  ];
}
