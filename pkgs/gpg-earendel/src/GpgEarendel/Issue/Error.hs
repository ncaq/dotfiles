-- | 副鍵の発行と秘密鍵の書き出しの失敗。
module GpgEarendel.Issue.Error
  ( IssueError (..)
  ) where

import GpgEarendel.Status (Novelty (..))
import GpgEarendel.Subkey (Capability, usageArgument)
import Himari

-- | 人に伝える時の、新しかったものの種類の名前。
noveltyName :: Novelty -> String
noveltyName = \case
  NewCertificate -> "証明書"
  NewUserIds -> "ユーザID"
  NewSignatures -> "署名や失効"
  NewSubkeys -> "副鍵"
  NewSecretKeys -> "秘密鍵"

data IssueError
  = -- | 発行も割り当ても頼まれていない。
    NothingToIssue
  | -- | 同じ能力が2回書かれている。
    DuplicatedCapability Capability
  | -- | 公開鍵のファイルの証明書が1つではない。
    NotSingleCertificate FilePath Int
  | -- | 公開鍵のファイルが既にJSONである。
    PublicKeyIsJson FilePath
  | -- | holderが`holders.json`に載っていない。
    UnknownHolder Text
  | -- | 公開鍵のファイルに、主鍵の鍵束には無いものがある。値は無いものの種類。
    StaleOffline [Novelty]
  | -- | 主鍵の鍵束に、どのholderにも載っていない副鍵がある。
    Undistributed [Text]
  | -- | 割り当てるように頼まれた鍵が、主鍵の鍵束の、失効も期限切れもしていない副鍵に無い。
    AdoptNotFound [Text]
  | -- | 失効も期限切れもしていない暗号の副鍵が無い。
    NoEncryptionSubkey
  | -- | holderが、主鍵の鍵束から書き出せる副鍵を持っていない。
    NothingToExport Text
  deriving stock (Eq, Show)

instance Exception IssueError where
  displayException = \case
    NothingToIssue ->
      "することがありません。--capabilityか--with-encryptか--adoptを指定してください"
    DuplicatedCapability capability ->
      "同じ能力の副鍵を一度に2つは発行しません: " <> usageArgument capability
    NotSingleCertificate path count ->
      path <> "の証明書が1つではありません: " <> show count <> "個"
    PublicKeyIsJson path -> path <> "はJSONです。公開鍵のファイルを指定してください"
    UnknownHolder holder ->
      convert holder
        <> "はholders.jsonに載っていません。新しく足すなら--create-holderを付けてください"
    StaleOffline novelties ->
      "公開鍵のファイルにあるものが、主鍵の鍵束にありません。"
        <> "主鍵の鍵束が古い写しではないかを確かめてください。"
        <> "このまま進めると公開鍵のファイルが古い状態に戻ります。主鍵の鍵束に無いもの: "
        <> unwords (fmap noveltyName novelties)
    Undistributed fingerprints ->
      "主鍵の鍵束に、どのholderにも載っていない副鍵があります。"
        <> "前の発行が途中で止まったのかもしれません。"
        <> "--adoptでholderへ割り当てるか、失効させてください: "
        <> unwords (fmap convert fingerprints)
    AdoptNotFound fingerprints ->
      "主鍵の鍵束の、失効も期限切れもしていない副鍵にありません: "
        <> unwords (fmap convert fingerprints)
    NoEncryptionSubkey -> "失効も期限切れもしていない暗号の副鍵がありません"
    NothingToExport holder ->
      convert holder <> "は、主鍵の鍵束から書き出せる副鍵を持っていません"
