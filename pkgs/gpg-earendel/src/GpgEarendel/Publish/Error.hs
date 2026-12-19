-- | 公開鍵の配布の失敗。
module GpgEarendel.Publish.Error
  ( PublishError (..)
  ) where

import GpgEarendel.Publish.Declaration (Destination, destinationName)
import GpgEarendel.Status (Novelty, noveltyName)
import Himari

data PublishError
  = -- | 外のコマンドが失敗した。
    ToolFailed FilePath [String] ExitCode Text
  | -- | 外のコマンドの出力を読めない。
    InvalidToolOutput FilePath [String] String
  | -- | GitHubへの登録に失敗したので、消した古い公開鍵を登録し直した。値は登録の失敗。
    GitHubRestored String
  | -- | GitHubへの登録にも、消した古い公開鍵の登録し直しにも失敗した。
    -- GitHubにはこの証明書の公開鍵が無い状態になっている。値は登録の失敗と、登録し直しの失敗。
    GitHubLost String String
  | -- | サーバが要求を断った。値はURLとHTTPの状態コードと本文。
    ServerRefused String Int Text
  | -- | サーバの応答を読めない。
    InvalidServerResponse String String
  | -- | 公開鍵のファイルがASCII armorではない。
    NotArmored FilePath
  | -- | サーバが受け取ったと答えた主鍵が、送ったものと違う。値は送ったものと、答えたもの。
    FingerprintMismatch Text Text
  | -- | Keybaseにこの証明書が載っていない。
    NotOnKeybase
  | -- | Keybaseが読む鍵束に、公開鍵のファイルにあるものが無い。値は無いものの種類。
    KeyringBehind [Novelty]
  | -- | 配れなかった組がある。
    PublishFailed [(Text, Destination)]
  deriving stock (Eq, Show)

instance Exception PublishError where
  displayException = \case
    ToolFailed program args code message ->
      program
        <> "が失敗しました("
        <> show code
        <> "): "
        <> unwords (program : args)
        <> "\n"
        <> convert message
    InvalidToolOutput program args message ->
      program <> "の出力を読めません: " <> unwords (program : args) <> "\n" <> message
    GitHubRestored failure ->
      "GitHubへ登録できなかったので、古い公開鍵を登録し直しました。登録の失敗:\n" <> failure
    GitHubLost failure restoreFailure ->
      "GitHubへ登録できず、消した古い公開鍵の登録し直しにも失敗しました。"
        <> "今はGitHubにこの証明書の公開鍵がありません。手で登録してください。登録の失敗:\n"
        <> failure
        <> "\n登録し直しの失敗:\n"
        <> restoreFailure
    ServerRefused url code body ->
      url <> "が要求を断りました(" <> show code <> "): " <> convert body
    InvalidServerResponse url message -> url <> "の応答を読めません: " <> message
    NotArmored path -> path <> "はASCII armorの公開鍵ではありません"
    FingerprintMismatch sent answered ->
      "サーバが受け取った主鍵が送ったものと違います。送ったもの: "
        <> convert sent
        <> "、サーバが答えたもの: "
        <> convert answered
    NotOnKeybase ->
      "Keybaseにこの証明書が載っていません。"
        <> "`keybase pgp update`は既に載っている証明書しか更新できないので、ここからは載せられません。"
        <> "先に`keybase pgp select`で載せてください"
    KeyringBehind novelties ->
      "Keybaseが読む鍵束に、公開鍵のファイルにあるものがありません。"
        <> "Keybaseは鍵束から公開鍵を読むので、このままでは古いものを送ってしまいます。"
        <> "先に./install.shで公開鍵を鍵束へ反映してください。鍵束に無いもの: "
        <> unwords (fmap noveltyName novelties)
    PublishFailed pairs ->
      "配れなかったものがあります: "
        <> unwords
          [ convert (name <> "→" <> destinationName destination)
          | (name, destination) <- pairs
          ]
