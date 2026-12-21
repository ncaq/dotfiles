/**
  device-mapperが起動のたびに出すIMAの警告を、カーネルの設定で止める。

  nixpkgsのカーネルの共通設定は`IMA=y`で、
  `IMA_DISABLE_HTABLE`は上流の既定の無効のまま。
  この組み合わせだと、
  device-mapperが初期化のたびに以下を警告として出す。

  ```
  device-mapper: core: CONFIG_IMA_DISABLE_HTABLE is disabled. Duplicate IMA measurements will not be recorded in the IMA log.
  ```

  出すかどうかはコンパイル時の設定だけで決まり、
  `ima=off`のようなカーネルパラメータでは消せない。
  そこで`IMA_DISABLE_HTABLE`を有効にして、
  同じ内容の測定も全てIMAのログへ記録させる。

  IMAのポリシーは読み込んでおらず測定自体が行われないので、
  記録の扱いを変えても何も変わらない。
  IMAを使うことにした時は、
  同じファイルの測定がログに重複して溜まることに注意する。

  `IMA=n`にしないのは、
  nixpkgsが鍵束の設定と並べて有効にしているものを、
  警告を消すためだけに外すのは変更として大きすぎるため。

  特定のカーネルの定義ではなく`boot.kernelPatches`に書くのは、
  どのカーネルでもnixpkgsの共通設定から同じ警告が出るため。
  カーネルを自前でビルドすることになるが、
  このディレクトリを読み込むホストは元々CPUに最適化したカーネルをビルドしているので、
  コストは変わらない。
*/
{ lib, ... }:
{
  boot.kernelPatches = [
    {
      name = "ima-disable-htable";
      patch = null;
      structuredExtraConfig = with lib.kernel; {
        IMA_DISABLE_HTABLE = yes;
      };
    }
  ];
}
