-- | 想定している失敗の型。
module MuseTunnelConnect.Failure
  ( ConfigFailure (..)
  , TunnelFailure (..)
  ) where

import Himari

-- | 引数と環境変数から、接続先とプロキシを揃えられない理由。
data ConfigFailure
  = -- | 引数が宛先のホストとポートの2つではない。受け取った引数。
    InvalidArguments [Text]
  | -- | 宛先のホストとして使えない文字を含むか、空である。その値。
    InvalidDestinationHost Text
  | -- | 宛先のポートが1から65535までの10進数ではない。その値。
    InvalidDestinationPort Text
  | -- | 環境変数`HTTPS_PROXY`が無いか空である。
    MissingProxy
  | -- | 環境変数`HTTPS_PROXY`がホストを持つURLとして読めない。
    --
    -- 値は認証情報を含むことがあるので持たない。
    InvalidProxyUrl
  | -- | 環境変数`HTTPS_PROXY`のスキームが`http`ではない。そのスキーム。無ければ`Nothing`。
    --
    -- tailnet用のプロキシへは平文のTCPで繋いで認証情報を送るので、
    -- TLSで話すプロキシを指している時は送らずに止める。
    UnsupportedProxyScheme (Maybe Text)
  deriving stock (Eq, Show)

instance Exception ConfigFailure where
  displayException = \case
    InvalidArguments arguments ->
      "引数は宛先のホストとポートの2つです: " <> show arguments
    InvalidDestinationHost host -> "宛先のホストとして読めません: " <> convert host
    InvalidDestinationPort port -> "宛先のポートとして読めません: " <> convert port
    MissingProxy -> "環境変数HTTPS_PROXYが必要です"
    InvalidProxyUrl -> "環境変数HTTPS_PROXYをURLとして読めません"
    UnsupportedProxyScheme scheme ->
      "環境変数HTTPS_PROXYのスキームはhttpだけに対応しています: "
        <> maybe "スキームがありません" convert scheme

-- | トンネルを開けなかったか、開いた後に中継を続けられなかった。
data TunnelFailure
  = -- | プロキシのホストからアドレスを引けなかった。名前解決の例外の表示を持つ。
    Unresolvable Text
  | -- | 引けたどのアドレスにも接続できなかった。最後に試したアドレスの入出力の例外の表示を持つ。
    Unreachable Text
  | -- | 接続した後、CONNECTのリクエストの送信か応答の受信で入出力に失敗した。
    -- 入出力の例外の表示を持つ。
    HandshakeFailed Text
  | -- | 最後に試したアドレスへの接続が、上限の時間までに終わらなかった。
    ConnectTimedOut
  | -- | 接続した後、CONNECTの応答のヘッダが上限の時間までに終わらなかった。
    ResponseTimedOut
  | -- | CONNECTの応答のヘッダが終わる前にプロキシが接続を閉じた。
    ProxyClosed
  | -- | CONNECTの応答のヘッダが上限の長さを超えても終わらなかった。
    OversizedResponse
  | -- | CONNECTの応答をHTTPの応答として読めなかった。パーサの理由を持つ。
    MalformedResponse Text
  | -- | プロキシが成功ではない状態コードを返した。状態コードと理由の句を持つ。
    Rejected Int Text
  | -- | 中継の途中で入出力に失敗した。入出力の例外の表示を持つ。
    Interrupted Text
  deriving stock (Eq, Show)

instance Exception TunnelFailure where
  displayException = \case
    Unresolvable reason -> "プロキシのアドレスを引けませんでした: " <> convert reason
    Unreachable reason -> "プロキシに接続できませんでした: " <> convert reason
    HandshakeFailed reason -> "プロキシとのCONNECTのやり取りに失敗しました: " <> convert reason
    ConnectTimedOut -> "プロキシへの接続を待ち切れませんでした"
    ResponseTimedOut -> "プロキシのCONNECTの応答を待ち切れませんでした"
    ProxyClosed -> "プロキシがCONNECTに応答せずに接続を閉じました"
    OversizedResponse -> "CONNECTの応答のヘッダが長すぎます"
    MalformedResponse reason -> "CONNECTの応答を読めませんでした: " <> convert reason
    Rejected status reason ->
      "プロキシがCONNECTを拒否しました: " <> show status <> " " <> convert reason
    Interrupted reason -> "中継が途中で失敗しました: " <> convert reason
