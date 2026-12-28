# 自動化の条件と操作のうち、複数のファイルで使う形を組み立てる関数。
_: {
  _module.args.homeAssistantAutomation = {
    stateIs = entity_id: state: {
      condition = "state";
      inherit entity_id state;
    };

    act = action: entity_id: {
      inherit action;
      target = { inherit entity_id; };
    };

    # `switchbot-remote.nix`のアクションで、赤外線のリモコンのボタンを押す。
    pressRemoteButton = entity_id: button: {
      action = "switchbot_remote.press_button";
      data = { inherit entity_id button; };
    };
  };
}
