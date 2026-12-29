# ダッシュボードのカードを組み立てる関数。
_:
let
  performOnTap =
    perform_action: data: card:
    card
    // {
      tap_action = {
        action = "perform-action";
        inherit perform_action data;
      };
    };
  actionButton =
    icon: name: perform_action: data:
    performOnTap perform_action data {
      type = "button";
      inherit icon name;
      show_state = false;
    };
  tile = name: entity: {
    type = "tile";
    inherit name entity;
  };
  withFeatures =
    features: card:
    card
    // {
      features = map (type: { inherit type; }) features;
      grid_options.columns = "full";
    };
in
{
  _module.args.homeAssistantCard = {
    inherit tile withFeatures;

    section = cards: {
      type = "grid";
      inherit cards;
    };

    heading = icon: heading: {
      type = "heading";
      inherit icon heading;
    };

    # 押すとその場で実行する。
    # 既定では、押すとエンティティの詳細が開く。
    inherit performOnTap;

    # 赤外線のリモコンのボタンを、名前で押す(`switchbot-remote.nix`)。
    # 拒否される名前もあるので、押せることを実際の照明で確かめたボタンだけを使う。
    remoteButton =
      icon: name: entity_id:
      actionButton icon name "switchbot_remote.press_button" {
        inherit entity_id;
        button = name;
      };

    # Alexaのアプリで作った定型アクションを実行する。
    # 家中の家電をまとめて動かすものがあり、押し間違えると戻すのが面倒なので、必ず確認を挟む。
    alexaRoutine =
      icon: name: confirmation: entity_id:
      let
        button = actionButton icon name "button.press" { inherit entity_id; };
      in
      button
      // {
        tap_action = button.tap_action // {
          confirmation.text = confirmation;
        };
      };

    # Alexaのアラームなどは、何も掛かっていない間は利用不可になる。
    whenAvailable =
      card:
      card
      // {
        visibility = [
          {
            condition = "state";
            inherit (card) entity;
            state_not = "unavailable";
          }
        ];
      };

    airConditioner =
      entity:
      withFeatures [
        "climate-hvac-modes"
        "target-temperature"
      ] (tile "エアコン" entity);

    # `entities`は、グラフの線の名前とエンティティのIDの組の一覧。
    dailyGraph = title: entities: {
      type = "history-graph";
      inherit title entities;
      hours_to_show = 24;
    };
  };
}
