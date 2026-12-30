/**
  Home Assistantの音声アシスタントから、faster-whisperで音声を文字に起こせるようにする。

  統合は画面から追加する。
  Wyoming Protocolを選んで、ホストに`faster-whisper`を、ポートに`local.fasterWhisper.port`の値を入れる。
  ホストのavahiの広告からは見付からない。
  自宅LANへはmacvlanで繋がっていて、macvlanとその元のインタフェースを持つホストは互いに話せない。
*/
_: { local.fasterWhisper.clients = [ "hass" ]; }
