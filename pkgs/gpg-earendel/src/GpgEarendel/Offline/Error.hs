-- | 主鍵の鍵束への操作の失敗。
module GpgEarendel.Offline.Error
  ( OfflineError (..)
  ) where

import Himari

data OfflineError
  = -- | 鍵束のディレクトリが無い。
    HomeNotFound FilePath
  | -- | 鍵束に主鍵の秘密鍵が無い。
    PrimarySecretNotFound FilePath Text
  | -- | パスフレーズを続けて誤った。
    BadPassphrase
  | -- | gpgが失敗した。
    OfflineGpgFailed [String] ExitCode Text
  | -- | 副鍵を足したのに、gpgが足した鍵のフィンガープリントを知らせなかった。
    CreatedKeyNotReported Text
  | -- | 書き出す先が既にある。
    OutputExists FilePath
  | -- | 書き出す先のディレクトリが無いか、書き込めない。
    OutputDirectoryNotWritable FilePath
  | -- | 書き出したファイルにある副鍵が、頼んだものと違う。
    UnexpectedExport FilePath [Text] [Text]
  deriving stock (Eq, Show)

instance Exception OfflineError where
  displayException = \case
    HomeNotFound home -> "鍵束のディレクトリがありません: " <> home
    PrimarySecretNotFound home fingerprint ->
      home <> "に主鍵" <> convert fingerprint <> "の秘密鍵がありません"
    BadPassphrase -> "パスフレーズが誤っています"
    OfflineGpgFailed args code message ->
      "gpgが失敗しました("
        <> show code
        <> "): gpg "
        <> unwords args
        <> "\n"
        <> convert message
    CreatedKeyNotReported output ->
      "gpgが足した副鍵のフィンガープリントを知らせませんでした:\n" <> convert output
    OutputExists path -> path <> "は既にあります。上書きしないので、消すか別の名前にしてください"
    OutputDirectoryNotWritable directory ->
      directory <> "が無いか、書き込めません。秘密鍵を書き出せる場所を指定してください"
    UnexpectedExport path expected actual ->
      path
        <> "に書き出された副鍵が頼んだものと違います。頼んだもの: "
        <> unwords (fmap convert expected)
        <> " 書き出されたもの: "
        <> unwords (fmap convert actual)
