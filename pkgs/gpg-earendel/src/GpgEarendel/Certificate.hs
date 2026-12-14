-- | 公開鍵のファイルから読み取った証明書。
--
-- JSONへそのまま書き出す形にしている。
-- Nixが`builtins.fromJSON`で読んで、純粋な関数で仕分けられることを狙っている。
-- 例えば認証の能力を持つ鍵から`authorizedKey`を取り出して`authorized_keys`に書ける。
-- 失効した鍵では`ssh`も`authorizedKey`も`null`にしているので、`revoked`を見落としてもその鍵は入らない。
-- 期限切れの鍵は`revoked`が`false`のままだが、
-- `authorizedKey`には主鍵の期限も合わせた`expiry-time`を付けているので、期限の判定はsshdに任せられる。
--
-- `revoked`はgpgが判定した有効性をそのまま写している。
-- gpgは主鍵が失効していると、それ自体は失効していないユーザIDや副鍵も失効したものとして扱うので、
-- 主鍵を失効させた証明書では全てが`true`になる。
-- 個々の失効は`signatures`の失効の署名から分かる。
--
-- 読む時刻によって変わる値は入れない。
-- gpgは期限切れの鍵の状態を`e`にするが、元のファイルが同じでも時刻が進むだけで変わってしまう。
-- 代わりに有効期限の日時を入れる。
-- 同じ理由で、主鍵の行の大文字の能力のような、副鍵の期限切れを加味した値も入れない。
-- 一時的な鍵束で読むので、信用の度合いも意味を持たないため入れない。
module GpgEarendel.Certificate
  ( Keyring (..)
  , Certificate (..)
  , PublicKey (..)
  , Capabilities (..)
  , KeyDatum (..)
  , UserId (..)
  , Signature (..)
  , SignatureCheck (..)
  , RevocationReason (..)
  ) where

import GpgEarendel.Named (Named)
import GpgEarendel.Preference (Preferences)
import GpgEarendel.Time (Time)
import Himari

-- | ファイルの全体。
--
-- 1つのファイルに複数の証明書が入っていることもあるので、配列にする。
newtype Keyring = Keyring
  { certificates :: [Certificate]
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Keyring

-- | 主鍵と、それに結び付いたユーザIDと副鍵。
data Certificate = Certificate
  { primaryKey :: PublicKey
  , userIds :: [UserId]
  , subkeys :: [PublicKey]
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Certificate

-- | 主鍵か副鍵。
--
-- aesonの`Key`と名前がぶつからないように`PublicKey`と呼ぶ。
data PublicKey = PublicKey
  { fingerprint :: Text
  , keyId :: Text
  , keygrip :: Text
  -- ^ gpg-agentが鍵を指す名前。`sshcontrol`に書くのはこれ。
  , revoked :: Bool
  , algorithm :: Named
  , curve :: Maybe Text
  -- ^ 楕円曲線の名前。RSAのように曲線を使わないものは`null`。
  , length :: Int
  , created :: Time
  , expires :: Maybe Time
  , capabilities :: Capabilities
  -- ^ 鍵そのものが持つ能力。
  , ssh :: Maybe Text
  -- ^ 認証の能力を持つ鍵の、OpenSSHの形式の公開鍵。
  -- 失効した鍵では`Nothing`にする。
  , authorizedKey :: Maybe Text
  -- ^ `ssh`を`authorized_keys`にそのまま書ける1行にしたもの。
  -- `ssh`が`Nothing`の鍵では`Nothing`にする。
  -- SSHはOpenPGPの有効期限を見ないので、`expiry-time`でsshdに期限を判定させる。
  -- 期限は鍵自身と、副鍵なら主鍵の有効期限のうち早い方にする。
  -- 主鍵が期限切れになると副鍵も使えなくなるためである。
  -- どちらにも期限が無ければ`expiry-time`を付けない。
  , keyData :: [KeyDatum]
  , signatures :: [Signature]
  -- ^ 主鍵なら主鍵に直接付いた署名、副鍵なら主鍵と結び付ける署名と失効。
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] PublicKey

data Capabilities = Capabilities
  { certify :: Bool
  , sign :: Bool
  , encrypt :: Bool
  , authenticate :: Bool
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Capabilities

-- | 公開鍵の素材の1つ。
--
-- 曲線の識別子や公開鍵の点のような、アルゴリズムごとの値を順に持つ。
data KeyDatum = KeyDatum
  { index :: Int
  , bits :: Int
  , value :: Text
  -- ^ 16進数。
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] KeyDatum

data UserId = UserId
  { userId :: Text
  , hash :: Text
  -- ^ gpgがユーザIDを指すのに使うハッシュ。
  , primary :: Bool
  , revoked :: Bool
  , created :: Maybe Time
  -- ^ 自己署名の日時。失効したユーザIDでは`null`になる。
  , expires :: Maybe Time
  , preferences :: Preferences
  , signatures :: [Signature]
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] UserId

data Signature = Signature
  { signatureClass :: Named
  , exportable :: Bool
  , check :: SignatureCheck
  , algorithm :: Named
  , hashAlgorithm :: Named
  , issuerKeyId :: Text
  , issuerFingerprint :: Maybe Text
  , issuerUserId :: Maybe Text
  -- ^ 署名した鍵が鍵束に無い時と、検証の途中で失敗した時は`null`。
  , created :: Time
  , expires :: Maybe Time
  , revocationReason :: Maybe RevocationReason
  }
  deriving stock (Eq, Generic, Show)
  deriving
    (ToJSON)
    via CustomJSON '[FieldLabelModifier '[Rename "signatureClass" "class"]] Signature

-- | gpgが署名を検証した結果。
data SignatureCheck
  = Good
  | Bad
  | -- | 署名した鍵が鍵束に無いので検証できない。
    MissingKey
  | -- | 検証の途中で失敗した。
    CheckError
  deriving stock (Eq, Show)

instance ToJSON SignatureCheck where
  toJSON =
    String . \case
      Good -> "good"
      Bad -> "bad"
      MissingKey -> "missingKey"
      CheckError -> "error"

data RevocationReason = RevocationReason
  { code :: Named
  , comment :: Maybe Text
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] RevocationReason
