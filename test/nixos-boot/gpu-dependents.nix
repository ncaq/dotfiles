/**
  GPUが無いと起動できないユニットの名前を、実機の構成から集める。

  型: { lib, config } -> { disabled :: [ String ], unstartable :: [ String ] }

  テストVMにはGPUのデバイスが無いので、それを渡すコンテナはbind mountに失敗して起動できない。

  ブートの時に起動するコンテナだけを集める。
  ソケットへの接続で起動するものはテストVMでは起動せず、
  無効化すると、待ち受けているソケットまで起動できなくなる。
*/
{ lib, config }:
let
  units = map (name: "container@${name}.service") (
    lib.attrNames (
      lib.filterAttrs (_: container: container.autoStart && container.local.nvidia) config.containers
    )
  );
in
{
  disabled = units;
  unstartable = units;
}
