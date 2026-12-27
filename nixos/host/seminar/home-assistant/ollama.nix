/**
  Home AssistantからOllamaへ繋げるようにする。

  画面で統合を追加する時の接続先は`local.ollamaFailover.url`にする。
  モデルをメモリに残す秒数は、既定の-1だと一度話しかけただけでbulletのVRAMが空かなくなるので、
  会話エージェントの設定で短くする。
*/
_: {
  local.ollamaFailover.clients = [ "hass" ];
}
