/**
  NixOS Testのテストスクリプトを、`.py`のファイルから組み立てる関数の組。
  テストスクリプトを`.py`に書く理由は`test/README.md`に書いている。

  # `.py`の書き方

  `.py`は`test`という名前の関数を定義する。
  test driverがテストスクリプトへ渡す大域変数(`machine`や`subtest`)も、Nixの値も、
  全て`test`の引数として受け取る。
  大域変数を直に読まないので、型検査器から見て普通のモジュールになる。

  ```python
  from test_driver.machine import BaseMachine

  def test(machine: BaseMachine, port: int) -> None:
      machine.wait_for_open_port(port, "::1")
  ```

  Nixの側は、渡す大域変数の名前と、引数にするNixの値を書く。
  引数の名前はPythonの側の名前なのでsnake_caseにする。

  ```nix
  testScript = localLib.nixosTestScript.fromFile ./foo.test.py {
    symbols = [ "machine" ];
    args.port = 8000;
  };
  ```

  読み込んだ`.py`の後ろに、以下の呼び出しが足される。

  ```python
  test(
      machine=machine,
      port=8000,
  )
  ```

  マシンの型は、VMとコンテナに共通の`BaseMachine`で受ける。
  `supportPackages`の`nspawn_network`のように、コンテナでしか使えないものを使う時は`NspawnMachine`で受ける。
  `subtest`は`Callable[[str], AbstractContextManager[None]]`で受ける。

  # なぜ引数で渡すか

  変数の定義を`.py`の前に足す方法や、`.py`の中のプレースホルダを置き換える方法では、
  `.py`だけを見た型検査器には、Nixから来る値が未定義の名前や文字列にしか見えない。
  引数にすれば、Nixから来る値の型が関数のシグネチャとして`.py`の中に書かれる。

  # なぜモジュールとして読み込ませずに連結するか

  test driverは、ビルドの時にテストスクリプトの全体をtyとruffで検査する。
  連結しておけば、`.py`の中身に加えて、足した呼び出しの引数の過不足と型も、
  マシンを起動する前に検査される。
*/
{ lib }:
let
  /**
    Nixの値をPythonのリテラルにする。
    JSONとほぼ同じ形だが、真偽値とnullの書き方が違うので`builtins.toJSON`は使えない。
    derivationとパスは、ストアのパスの文字列になる。
    文字列のコンテキストは保つので、参照したストアのパスはテストのマシンから読める。
  */
  toPython =
    value:
    if value == null then
      "None"
    else if lib.isBool value then
      if value then "True" else "False"
    else if lib.isInt value || lib.isFloat value || lib.isString value then
      builtins.toJSON value
    else if lib.isList value then
      "[${lib.concatMapStringsSep ", " toPython value}]"
    else if lib.isPath value || lib.isDerivation value then
      builtins.toJSON "${value}"
    else if lib.isAttrs value then
      "{${
        lib.concatStringsSep ", " (
          lib.mapAttrsToList (name: element: "${builtins.toJSON name}: ${toPython element}") value
        )
      }}"
    else
      throw "Pythonのリテラルにできない値です: ${builtins.typeOf value}";

  /**
    `test`を呼び出すPythonの文を返す。
    `symbols`は、test driverの大域変数のうち、同じ名前の引数として渡すものの名前のリスト。
    `args`は、名前からNixの値への属性集合で、Pythonのリテラルにして渡す。
    `subtest`に名前を渡すと、呼び出しをその名前の`subtest`の中に入れる。
  */
  call =
    {
      symbols ? [ ],
      args ? { },
      subtest ? null,
    }:
    let
      indent = lib.optionalString (subtest != null) "    ";
    in
    lib.concatMapStrings (line: "${line}\n") (
      lib.optional (subtest != null) "with subtest(${builtins.toJSON subtest}):"
      ++ [ "${indent}test(" ]
      ++ map (name: "${indent}    ${name}=${name},") symbols
      ++ lib.mapAttrsToList (name: value: "${indent}    ${name}=${toPython value},") args
      ++ [ "${indent})" ]
    );

  /**
    `.py`のファイルを読み込んで、その後ろに`call`の結果を足す。
    最初の引数がファイルで、次の引数は`call`と同じ。
  */
  fromFile = file: spec: builtins.readFile file + "\n\n" + call spec;

  /**
    `test/support`のモジュールを、テストスクリプトから`import`できるようにする。
    `testers.runNixOSTest`の`extraPythonPackages`に渡す。

    ```nix
    testers.runNixOSTest {
      extraPythonPackages = localLib.nixosTestScript.supportPackages;
    }
    ```

    何を置くかは`test/README.md`に書いている。
  */
  supportPackages = pythonPackages: [
    (pythonPackages.buildPythonPackage {
      pname = "nixos-test-support";
      version = "0";
      pyproject = false;
      # `nspawn_postgresql`が使う。
      dependencies = [ pythonPackages.psycopg ];
      src = lib.fileset.toSource {
        root = ../test/support;
        fileset = lib.fileset.fileFilter (file: file.hasExt "py") ../test/support;
      };
      installPhase = ''
        runHook preInstall
        install -D --mode=0444 --target-directory="$out/${pythonPackages.python.sitePackages}" ./*.py
        runHook postInstall
      '';
    })
  ];

  # 以下は末尾の`assert`のための入力。
  literals = toPython {
    flag = true;
    missing = null;
    names = [
      "a"
      "b"
    ];
    nested.count = 1;
    quoted = "say \"hi\"\n";
  };
  expectedLiterals = ''{"flag": True, "missing": None, "names": ["a", "b"], "nested": {"count": 1}, "quoted": "say \"hi\"\n"}'';
  plainCall = call {
    symbols = [ "machine" ];
    args.port = 8000;
  };
  expectedPlainCall = ''
    test(
        machine=machine,
        port=8000,
    )
  '';
  subtestCall = call {
    symbols = [ "machine" ];
    subtest = "topic";
  };
  expectedSubtestCall = ''
    with subtest("topic"):
        test(
            machine=machine,
        )
  '';
  # ストアのパスを指す値。`lib/`は`pkgs`を受け取らないので、自分自身のファイルで確かめる。
  storePath = ./nixos-test-script.nix;
  # derivationと同じ形の属性集合。
  fakeDerivation = {
    type = "derivation";
    outPath = "${storePath}";
  };
  derivationLiteral = toPython fakeDerivation;
  # リストと属性集合の中に入れた、ストアのパスの文字列。
  nestedLiteral = toPython {
    commands = [ fakeDerivation.outPath ];
  };
in
assert lib.assertMsg (literals == expectedLiterals) "Nixの値をPythonのリテラルにした結果が違います: ${literals}";
assert lib.assertMsg (plainCall == expectedPlainCall) "`test`の呼び出しの形が違います: ${plainCall}";
assert lib.assertMsg (
  subtestCall == expectedSubtestCall
) "`subtest`の中に入れた呼び出しの形が違います: ${subtestCall}";
# 文字列のコンテキストを落とすと、参照したストアのパスがテストのマシンから読めなくなる。
# 評価もビルドの時の検査も通ったまま、マシンの中で初めて落ちるので、ここで確かめる。
assert lib.assertMsg (builtins.hasContext (toPython storePath)) "パスのリテラルが文字列のコンテキストを保っていません";
assert lib.assertMsg (
  derivationLiteral == builtins.toJSON fakeDerivation.outPath
) "derivationがストアのパスの文字列になりません: ${derivationLiteral}";
assert lib.assertMsg (builtins.hasContext derivationLiteral) "derivationのリテラルが文字列のコンテキストを保っていません";
assert lib.assertMsg (builtins.hasContext nestedLiteral) "リストと属性集合の中の文字列が、文字列のコンテキストを保っていません";
{
  inherit
    toPython
    call
    fromFile
    supportPackages
    ;
}
