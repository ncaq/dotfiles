# LLMで利用するプロンプトを連結して提供するモジュール。
#
# NixOSやhome-managerのモジュールには依存しないように、
# 独立して記述します。
{
  lib,
  pkgs,
  inputs,
  ...
}:
let
  # 指定ディレクトリ群の直下にある全ての.mdファイルをreadFileした文字列リストを返す。
  # 手動で並べると追加時に書き漏れが起きやすいため、
  # ディレクトリから自動収集する用途で使う。
  # 結果の順序は雑に処理しているため、
  # 順序が重要ならば手動で並べてください。
  readMdFiles =
    dirs:
    let
      readOneDir =
        dir:
        let
          mdFiles = lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".md" name) (
            builtins.readDir dir
          );
        in
        map (name: builtins.readFile (lib.path.append dir name)) (lib.attrNames mdFiles);
    in
    lib.concatMap readOneDir dirs;
  # 連結したプロンプト同士の境界に挟む区切り。
  # 全ての用途で同じ区切りを使うため、
  # 変更が一箇所で済むように束縛します。
  promptSeparator = "\n---\n\n";
  # AIの振る舞いとユーザの方針を決める部分で、
  # チャット向けのプロンプトはフル版もミニ版もこれを土台にします。
  chatBase = readMdFiles [
    ./assistant
    ./output
    ./user
  ];
  # 必要な時だけ読み込ませる個人的な情報は、
  # リポジトリの`plugins/ncaq-profile`にスキルとして置いています。
  profilePlugin = ../plugins/ncaq-profile;
  # スキル名からスキルのディレクトリへの属性集合です。
  # `SKILL.md`を持つディレクトリだけをスキルとみなします。
  # コーディングエージェントへ渡すスキルと連結するスキルが食い違わないように、
  # 列挙はここだけで行います。
  profileSkills =
    let
      dir = profilePlugin + "/skills";
    in
    lib.mapAttrs (name: _type: dir + "/${name}") (
      lib.filterAttrs (
        name: type: type == "directory" && builtins.pathExists (dir + "/${name}/SKILL.md")
      ) (builtins.readDir dir)
    );
  # スキルの機構を持たないサービス向けに、
  # 各スキルの本文をfrontmatterを取り除いて読み込みます。
  # frontmatterはスキルの呼び出しのための情報なので、
  # 連結したプロンプトには不要です。
  # SKILL.mdはfrontmatterを必ず持つので、
  # 開きか閉じの`---`が無い場合は書き損じとしてビルドを失敗させます。
  # 黙って通すと、
  # そのスキルの本文が丸ごと消えたりfrontmatterが混ざったりしても気付けないためです。
  readSkillBodies =
    skills:
    let
      stripFrontmatter =
        name: text:
        let
          afterOpen = lib.splitString "\n---\n" (lib.removePrefix "---\n" text);
        in
        if !lib.hasPrefix "---\n" text then
          throw "${name}/SKILL.md: frontmatterの開きの`---`がありません"
        else if lib.length afterOpen < 2 then
          throw "${name}/SKILL.md: frontmatterの閉じの`---`がありません"
        else
          lib.removePrefix "\n" (lib.concatStringsSep "\n---\n" (lib.tail afterOpen));
    in
    lib.mapAttrsToList (
      name: path: stripFrontmatter name (builtins.readFile (path + "/SKILL.md"))
    ) skills;
  # 文字数の上限を検査した上でテキストをファイルにします。
  # 上限を超えている場合はビルドを失敗させます。
  #
  # `builtins.stringLength`はバイト数を返すため、
  # 日本語を含むテキストでは文字数と一致せず検査に使えません。
  # UTF-8の継続バイト(0x80-0xBF)を取り除いてからバイト数を数えると、
  # ロケール設定に依存せずにコードポイント数が得られます。
  # `wc -m`はロケール依存でビルド環境では期待通りに動かないため使いません。
  writeTextWithMaxChars =
    name: maxChars: text:
    pkgs.runCommand name
      {
        inherit text maxChars;
        passAsFile = [ "text" ];
      }
      ''
        chars=$(tr -d '\200-\277' < "$textPath" | wc -c)
        if [ "$maxChars" -lt "$chars" ]; then
          echo "$name: $chars characters exceed the limit of $maxChars characters" >&2
          exit 1
        fi
        cp "$textPath" "$out"
      '';
in
{
  options.prompt = {
    chatAssistant = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "スキルの機構を持たないチャット向けに、個人的な情報まで全て連結したテキスト";
    };
    chatAssistantMini = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "スキルで個人的な情報を補えるClaudeや、カスタム指示の入力欄に文字数制限があるサービス向けの、上限を検査済みのプロンプトファイル";
    };
    codingAgent = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "コーディングエージェント向けのカスタムプロンプトを連結したテキスト";
    };
    profilePlugin = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      description = "個人的な情報をスキルとして持つClaudeプラグインのディレクトリ";
    };
    profileSkills = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      readOnly = true;
      description = "`profilePlugin`のスキル名からスキルのディレクトリへの属性集合";
    };
  };

  config.prompt = {
    inherit profilePlugin profileSkills;
    # Grokなどスキルの機構を持たないサービスは、
    # 必要な時に情報を読み込みに行けないので全部を渡します。
    chatAssistant = lib.concatStringsSep promptSeparator (
      chatBase
      ++ readSkillBodies profileSkills
      ++ [
        # 簡単な自己紹介。
        # スキルにはURLだけを載せていますが、
        # webを読めるとは限らないので本文を渡します。
        (builtins.readFile "${inputs.www-ncaq-net}/site/about.md")
      ]
    );
    # ミニ版は個人的な情報をスキルで補えるClaudeのチャットと、
    # 文字数制限の厳しいサービスの両方に貼り付けるためのものです。
    # 上限を超えていないことをビルド時に保証します。
    # Grokのカスタム指示自体は12000文字入りますが、
    # Custom Agentsの指示欄は1つあたり4000文字であり、
    # 過去には全体の上限が一時的に4000文字へ縮小されたこともあるため、
    # 安全側に倒して4000文字を基準にします。
    chatAssistantMini = writeTextWithMaxChars "chat-assistant-mini.md" 4000 (
      lib.concatStringsSep promptSeparator chatBase
    );
    # codingAgentのcontextは貴重なので、
    # 全ての作業に関わるものだけを常に読ませます。
    # 個人的な情報は`plugins/ncaq-profile`のスキルとして必要な時だけ読ませます。
    # `assistant`はチャット向けの役割の決まりなので含めません。
    codingAgent = lib.concatStringsSep promptSeparator (readMdFiles [
      ./output
      ./user
      ./coding-agent
    ]);
  };
}
