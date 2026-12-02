# LLMで利用するプロンプトを連結して提供するモジュール。
#
# NixOSやhome-managerのモジュールには依存しないように、
# 独立して記述します。
#
# 各ディレクトリの`.md`ファイルは置くだけで読み込まれます。
# 先頭にスキルのfrontmatterを書いたファイルは、
# コーディングエージェントへ常に読ませるプロンプトには含めず、
# 関係する作業の時だけ読まれるスキルとして渡します。
# ファイル名から拡張子を除いたものがスキルの名前になります。
# チャットのサービスはこのスキルを読めないので、
# チャット向けのプロンプトにはfrontmatterを除いた本文をそのまま含めます。
#
# スキルにするのは関係する作業の時だけ読めば足りるものです。
# 「調べものにはresearchスキルを使う」のように、
# 常に読ませないと忘れられがちな指示はスキルにしません。
# スキルを読むきっかけを逃しやすいものは、
# そのスキルを使うように指示する短いファイルを常に読ませる側に置きます。
{
  lib,
  pkgs,
  inputs,
  ...
}:
let
  # 先頭のYAMLのfrontmatterと本文を分けます。
  # frontmatterが無い時は`frontmatter`を`null`にして、全体を本文にします。
  # frontmatterの中に`---`の行は現れないので、
  # 最初の`---`の行でfrontmatterが終わるとみなします。
  # 本文の中のMarkdownの水平線は本文に残ります。
  splitFrontmatter =
    fileName: text:
    let
      parts = lib.splitString "\n---\n" (lib.removePrefix "---\n" text);
    in
    if !lib.hasPrefix "---\n" text then
      {
        frontmatter = null;
        body = text;
      }
    else if lib.length parts < 2 then
      throw "${fileName}: frontmatterを閉じる`---`の行がありません"
    else
      {
        frontmatter = lib.head parts;
        # frontmatterと本文の間の空行は本文に含めません。
        body = lib.removePrefix "\n" (lib.concatStringsSep "\n---\n" (lib.tail parts));
      };
  # 指定ディレクトリ群の直下にある全ての.mdファイルを読んで、
  # ファイルごとの`{ name, path, frontmatter, body }`のリストを返す。
  # `name`は拡張子を除いたファイル名です。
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
        map (
          fileName:
          let
            path = lib.path.append dir fileName;
          in
          {
            name = lib.removeSuffix ".md" fileName;
            inherit path;
          }
          // splitFrontmatter fileName (builtins.readFile path)
        ) (lib.attrNames mdFiles);
    in
    lib.concatMap readOneDir dirs;
  bodiesOf = map (file: file.body);
  isSkill = file: file.frontmatter != null;
  # スキルとして読み込まれる形になっているかを検査します。
  # Agent Skillsの仕様では`name`はスキルのディレクトリ名と一致する小文字と数字とハイフンの並びで、
  # `description`はエージェントがスキルを読むかを判断するのに使う必須の項目です。
  # 書き損じてもエラーにはならず、
  # 読む側によってはスキルが読まれなかったり違う名前で読まれたりするので、ビルド時に検出します。
  checkSkill =
    file:
    let
      frontmatterLines = lib.splitString "\n" file.frontmatter;
    in
    assert lib.assertMsg (
      builtins.match "[a-z0-9]+(-[a-z0-9]+)*" file.name != null
    ) "${file.name}.md: スキルの名前に使えるのは小文字と数字とハイフンだけです";
    assert lib.assertMsg (lib.elem "name: ${file.name}" frontmatterLines)
      "${file.name}.md: frontmatterに`name: ${file.name}`がありません";
    assert lib.assertMsg (lib.any (lib.hasPrefix "description:") frontmatterLines)
      "${file.name}.md: frontmatterに`description`がありません";
    file;
  # 連結したプロンプト同士の境界に挟む区切り。
  # 全ての用途で同じ区切りを使うため、
  # 変更が一箇所で済むように束縛します。
  promptSeparator = "\n---\n\n";
  # AIの振る舞いそのものを決める部分で、
  # チャット向けのプロンプトはフル版もミニ版もこれを土台にします。
  assistantAndOutput = bodiesOf (readMdFiles [
    ./assistant
    ./output
  ]);
  # コーディングエージェントに渡すファイルで、
  # 常に読ませるプロンプトとスキルの両方を含みます。
  codingAgentFiles = readMdFiles [
    ./output
    ./environment
    ./coding-agent
  ];
  codingAgentSkillFiles = map checkSkill (lib.filter isSkill codingAgentFiles);
  codingAgentSkillNames = map (file: file.name) codingAgentSkillFiles;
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
assert lib.assertMsg (
  splitFrontmatter "test.md" "# 見出し\n" == {
    frontmatter = null;
    body = "# 見出し\n";
  }
) "frontmatterの無いファイルの全体を本文にできません";
assert lib.assertMsg (
  splitFrontmatter "test.md" "---\nname: test\n---\n\n# 見出し\n\n---\n\n本文\n" == {
    frontmatter = "name: test";
    body = "# 見出し\n\n---\n\n本文\n";
  }
) "frontmatterを取り除いて本文の水平線を残せません";
{
  options.prompt = {
    chatAssistant = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "通常のチャット向けのカスタムプロンプトを連結したテキスト";
    };
    chatAssistantMini = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "カスタム指示の入力欄に文字数制限があるサービス向けの、上限を検査済みのプロンプトファイル";
    };
    codingAgent = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "コーディングエージェントへ常に読ませるカスタムプロンプトを連結したテキスト";
    };
    codingAgentSkills = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      readOnly = true;
      description = "コーディングエージェントへ関係する作業の時だけ読ませるスキルの、名前から`SKILL.md`にするファイルへの辞書";
    };
  };

  config.prompt = {
    # チャットのサービスはスキルを読めないので、
    # スキルにしたファイルも本文を含めます。
    chatAssistant = lib.concatStringsSep promptSeparator (
      assistantAndOutput
      ++ bodiesOf (readMdFiles [
        ./environment
        ./user
      ])
      ++ [
        # 簡単な自己紹介。
        (builtins.readFile "${inputs.www-ncaq-net}/site/about.md")
        # 現在の自分の決済方法。
        (builtins.readFile "${inputs.www-ncaq-net}/site/entry/2025-12-28-14-43-14.md")
      ]
    );
    # ミニ版は文字数制限の厳しいサービスに貼り付けるためのものなので、
    # 上限を超えていないことをビルド時に保証します。
    # Grokのカスタム指示自体は12000文字入りますが、
    # Custom Agentsの指示欄は1つあたり4000文字であり、
    # 過去には全体の上限が一時的に4000文字へ縮小されたこともあるため、
    # 安全側に倒して4000文字を基準にします。
    chatAssistantMini = writeTextWithMaxChars "chat-assistant-mini.md" 4000 (
      lib.concatStringsSep promptSeparator assistantAndOutput
    );
    # codingAgentのcontextは貴重なので、
    # chatAssistantより厳選して少なめにします。
    # プログラミングに直接関係ない情報は省きます。
    # 関係する作業の時だけ読めば足りるものはスキルにして、
    # ここには含めません。
    codingAgent = lib.concatStringsSep promptSeparator (
      bodiesOf (lib.filter (file: !isSkill file) codingAgentFiles)
    );
    # 別のディレクトリに同じ名前のスキルがあると片方が黙って消えるので検出します。
    codingAgentSkills =
      assert lib.assertMsg (lib.allUnique codingAgentSkillNames)
        "スキルの名前が重なっています: ${toString codingAgentSkillNames}";
      lib.listToAttrs (map (file: lib.nameValuePair file.name file.path) codingAgentSkillFiles);
  };
}
