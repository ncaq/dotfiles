-- | keys.openpgp.orgへの公開鍵の送信。
--
-- 使うのはVKSのAPIで、仕様は<https://keys.openpgp.org/about/api>に書かれている。
-- `gpg --send-keys`は鍵束にある鍵しか送れないので、公開鍵のファイルをHTTPで直接送る。
--
-- 送ったものは載っているものに合わさるので、何度送っても同じ結果になる。
-- 送る前に載っているものと比べるのは、`--dry-run`で送る必要があるかを見せるためである。
--
-- サーバは送ったものをそのまま返さず、以下を除いて返す。
--
-- - 他の鍵による証明。比べる時に公開鍵のファイルの側からも除くので、違いとして数えない
-- - 確認の済んでいないメールアドレスのユーザID。
--   新しく足したユーザIDと見分けられないので除かずに比べ、確認が済むまで毎回送り直す。
--   送るたびに確認が済んでいないことを知らせるので、気付かないまま放っておくことにはならない
--
-- 確認の済んだアドレスが1つも無いと、サーバはユーザIDの無い公開鍵を返す。
-- gpgはユーザIDの無い公開鍵を、失敗にはせずに黙って捨てる。
-- 比べる鍵束が空のままになるので、証明書ごと載っていないものとして送ることになる。
-- サーバが公開鍵ではないものを返した時は、gpgが取り込みに失敗するので、送らずに失敗として伝える。
module GpgEarendel.Publish.KeysOpenpgpOrg
  ( Uploaded (..)
  , unconfirmed
  , publishToKeysOpenpgpOrg
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GpgEarendel.Gpg (GpgError (..), exportPublicArmored, ownNoveltiesOver)
import GpgEarendel.Publish.Error (PublishError (..))
import GpgEarendel.Publish.Type (Outcome (..), Target (..))
import GpgEarendel.Status (noveltyName)
import Himari
import Network.HTTP.Simple qualified as Http

-- | `POST /vks/v1/upload`の本文。
newtype Upload = Upload
  { keytext :: Text
  -- ^ ASCII armorの公開鍵。
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Upload

-- | `POST /vks/v1/upload`の応答のうち、使うものだけを読む。
data Uploaded = Uploaded
  { keyFpr :: Text
  -- ^ サーバが受け取った主鍵のフィンガープリント。
  , status :: Map Text Text
  -- ^ メールアドレスごとの状態。`published`なら、そのアドレスで引ける。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[FieldLabelModifier '[CamelToSnake]] Uploaded

-- | 公開鍵のファイルをkeys.openpgp.orgへ送る。
publishToKeysOpenpgpOrg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => String -> Bool -> Target -> m Outcome
publishToKeysOpenpgpOrg base dryRun target = do
  -- 送るのは、ファイルの中身そのものではなく、gpgが公開鍵として書き出し直したものにする。
  -- サーバに何かを頼む前に書き出して、秘密鍵の入ったファイルなら何も頼まずに止まる。
  keytext <- exportPublicArmored target.path
  let url = fingerprintUrl base target.fingerprint
  current <- fetch url
  -- 載っていなければ証明書ごと無いので、比べるまでもなく送る。
  -- 他の鍵による証明は、サーバが除いて返すので数えない。
  missing <- for current \served ->
    try (ownNoveltiesOver served target.path) >>= \case
      Right found -> pure found
      -- 公開鍵のファイルは上でgpgを通っているので、ここで取り込めないのはサーバが返した側である。
      -- gpgの失敗のままでは、消えた一時的なファイルしか示さず、何がおかしかったのかが分からない。
      Left (GpgFailed _ _ message) ->
        throwM
          ( InvalidServerResponse
              url
              ("gpgが公開鍵として取り込めないものが返りました\n" <> convert message)
          )
      Left failure -> throwM failure
  if
    | missing == Just [] -> pure AlreadyCurrent
    | dryRun -> pure WouldUpdate
    | otherwise -> do
        for_ missing \novelties ->
          logInfoN
            ("keys.openpgp.orgに無いもの: " <> convert (unwords (fmap noveltyName novelties)))
        uploaded <- upload base target keytext
        let waiting = unconfirmed uploaded.status
        unless (null waiting) do
          logWarnN
            ( "keys.openpgp.orgで確認されていないメールアドレスがあります。"
                <> "https://keys.openpgp.org/upload から公開鍵を送って確認のメールを受け取るまで、"
                <> "これらのアドレスでは引けません: "
                <> T.unwords waiting
            )
        pure Updated

-- | 確認が済んでいないメールアドレス。引数はアドレスごとの状態。
--
-- 状態は`unpublished`と`published`と`revoked`と`pending`の4つで、
-- 確認すれば引けるようになるのは、まだ確認のメールを頼んでいない`unpublished`と、
-- 確認のメールを送った後の`pending`だけである。
-- `revoked`はユーザIDを失効させたアドレスで、確認しても変わらないので含めない。
unconfirmed :: Map Text Text -> [Text]
unconfirmed = Map.keys . Map.filter (`elem` ["unpublished", "pending"])

-- | 主鍵のフィンガープリントで、載っている公開鍵を引くURL。
--
-- フィンガープリントは大文字で、`0x`を付けない決まりになっている。
fingerprintUrl :: String -> Text -> String
fingerprintUrl base fingerprint =
  base <> "/vks/v1/by-fingerprint/" <> convert (T.toUpper fingerprint)

-- | `fingerprintUrl`のURLから、載っている公開鍵を引く。載っていなければ`Nothing`。
fetch :: (MonadIO m, MonadThrow m) => String -> m (Maybe ByteString)
fetch url = do
  response <- Http.parseRequest url >>= Http.httpBS . agent
  case Http.getResponseStatusCode response of
    200 -> pure (Just (Http.getResponseBody response))
    404 -> pure Nothing
    code -> throwM (ServerRefused url code (TE.decodeUtf8Lenient (Http.getResponseBody response)))

-- | 公開鍵のファイルを送る。
upload :: (MonadIO m, MonadThrow m) => String -> Target -> Text -> m Uploaded
upload base target keytext = do
  let url = base <> "/vks/v1/upload"
  request <- Http.parseRequest ("POST " <> url)
  response <- Http.httpLBS (Http.setRequestBodyJSON Upload{keytext} (agent request))
  let body = Http.getResponseBody response
      code = Http.getResponseStatusCode response
  unless (code == 200) do
    throwM (ServerRefused url code (TE.decodeUtf8Lenient (BL.toStrict body)))
  uploaded <- either (throwM . InvalidServerResponse url) pure (eitherDecode @Uploaded body)
  unless (T.toUpper uploaded.keyFpr == T.toUpper target.fingerprint) do
    throwM (FingerprintMismatch target.fingerprint uploaded.keyFpr)
  pure uploaded

-- | 何が要求しているのかをサーバの側で見分けられるようにする。
agent :: Http.Request -> Http.Request
agent = Http.setRequestHeader "User-Agent" ["gpg-earendel"]
