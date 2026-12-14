-- | 証明書のJSONへの書き出し。
module GpgEarendel.Json
  ( encodeKeyring
  , jsonPath
  ) where

import Data.Aeson.Encode.Pretty (Config (..), Indent (..), defConfig, keyOrder)
import Data.ByteString.Lazy qualified as BL
import GpgEarendel.Certificate (Keyring)
import Himari

-- | 人がエディタで開いて検索しながら読めるように、字下げして書き出す。
--
-- prettierがJSONを整形し直しても変わらない形にしている。
-- prettierは中身が1行に収まる配列を1行に畳むので、
-- 数や文字列だけの配列を作らず、配列の要素は必ずオブジェクトにしている。
-- オブジェクトはこちらが改行した通りに残る。
--
-- キーはaesonが文字の順に並べてしまうので、読む順に並べ直す。
--
-- 配列の要素は並べ替えず、gpgが一覧に出した鍵ブロックの順のままにする。
-- gpgが鍵をどう認識しているかをそのまま映すためである。
-- 鍵ブロックの順は作成日時の順とは限らず、取り込み直しや編集で変わることもある。
encodeKeyring :: Keyring -> ByteString
encodeKeyring =
  BL.toStrict
    . encodePretty'
      defConfig
        { confIndent = Spaces 2
        , confCompare = keyOrder order <> compare
        , confTrailingNewline = True
        }
 where
  order =
    [ "certificates"
    , "primaryKey"
    , "userIds"
    , "subkeys"
    , "fingerprint"
    , "keyId"
    , "keygrip"
    , "userId"
    , -- 優先順位の中でも共通鍵暗号を先にする。
      -- ユーザIDには`symmetric`が無いので、ユーザIDの`hash`の位置は変わらない。
      "symmetric"
    , "hash"
    , "primary"
    , "revoked"
    , "class"
    , "exportable"
    , "check"
    , "algorithm"
    , "hashAlgorithm"
    , "curve"
    , "length"
    , "issuerKeyId"
    , "issuerFingerprint"
    , "issuerUserId"
    , "created"
    , "expires"
    , "revocationReason"
    , "code"
    , "comment"
    , "capabilities"
    , "certify"
    , "sign"
    , "encrypt"
    , "authenticate"
    , "ssh"
    , "authorizedKey"
    , "preferences"
    , "compression"
    , "aead"
    , "features"
    , "modificationDetection"
    , "keyserverNoModify"
    , "keyData"
    , "index"
    , "bits"
    , "value"
    , "signatures"
    , "id"
    , "name"
    , "unix"
    , "iso"
    ]

-- | 公開鍵のファイルの隣に置くJSONのパス。
--
-- `key/ncaq-public-key.asc`なら`key/ncaq-public-key.json`になる。
-- 拡張子が既に`.json`だと元のファイルを上書きしてしまうので`Nothing`にする。
jsonPath :: FilePath -> Maybe FilePath
jsonPath path
  | takeExtension path == ".json" = Nothing
  | otherwise = Just (replaceExtension path "json")
