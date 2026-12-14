-- | 実際のgpgで作った鍵を、実際のgpgで読むテスト。
--
-- 鍵は`Fixture.generateKeyring`がテストのたびに作る。
-- 作るのに数秒かかるので、作って読むのは一度だけにして、各テストで共有する。
module Spec.GpgSpec (tests) where

import Data.List qualified as L
import Data.Text qualified as T
import Fixture
import GpgEarendel.Certificate
import GpgEarendel.Gpg
import GpgEarendel.Named
import GpgEarendel.Preference
import GpgEarendel.Time
import Himari
import Test.Sandwich

data Loaded = Loaded
  { generated :: Generated
  , keyring :: Keyring
  }

loaded :: Label "loaded" Loaded
loaded = Label

-- | 1つ目の証明書。
firstCertificate
  :: (HasLabel context "loaded" Loaded, MonadIO m, MonadReader context m) => m Certificate
firstCertificate = do
  Loaded{keyring} <- getContext loaded
  case keyring.certificates of
    certificate : _ -> pure certificate
    [] -> expectationFailure "証明書がありません"

-- | 能力を`csea`の文字で並べる。
letters :: Capabilities -> String
letters c =
  [l | (l, True) <- [('c', c.certify), ('s', c.sign), ('e', c.encrypt), ('a', c.authenticate)]]

tests :: TopSpec
tests = introduceWith "テスト鍵を作って読む" loaded (\action -> withLoaded (void . action)) do
  it "ファイルの中の証明書を順に読む" do
    Loaded{generated, keyring} <- getContext loaded
    fmap (.primaryKey.fingerprint) keyring.certificates
      `shouldBe` [generated.first, generated.second]
  it "副鍵の能力と失効と、失効していない認証の鍵だけのSSHの公開鍵を読む" do
    certificate <- firstCertificate
    fmap (\k -> (letters k.capabilities, k.revoked, isJust k.ssh)) certificate.subkeys
      `shouldBe` [ ("e", False, False)
                 , ("s", False, False)
                 , ("a", False, True)
                 , ("sa", False, True)
                 , ("a", True, False)
                 ]
  it "SSHの公開鍵はOpenSSHの形式で読む" do
    certificate <- firstCertificate
    for_ (mapMaybe (.ssh) certificate.subkeys) \ssh ->
      T.isPrefixOf "ssh-ed25519 " ssh `shouldBe` True
  it "authorized_keysの行は、SSHの公開鍵を持つ鍵だけに作り、末尾をSSHの公開鍵にする" do
    -- 期限の選び方は`Spec.ListingSpec`で確かめる。
    certificate <- firstCertificate
    for_ certificate.subkeys \k ->
      case (k.ssh, k.authorizedKey) of
        (Just ssh, Just line) -> T.isSuffixOf (" " <> ssh) line `shouldBe` True
        (Nothing, Nothing) -> pure ()
        other -> expectationFailure ("SSHの公開鍵と行が食い違っています: " <> show other)
  it "期限切れの副鍵は、失効にせず有効期限を読む" do
    certificate <- firstCertificate
    -- 2番目の副鍵が、固定した過去の時刻に1年の期限で作った署名の副鍵である。
    ((\k -> (k.revoked, k.created.unix, (.unix) <$> k.expires)) <$> certificate.subkeys ^? ix 1)
      `shouldBe` Just (False, 1577836800, Just 1609372800)
  it "失効の理由と、エスケープを戻した説明を読む" do
    certificate <- firstCertificate
    let revocations =
          [r | k <- certificate.subkeys, s <- k.signatures, Just r <- [s.revocationReason]]
    revocations
      `shouldBe` [ RevocationReason
                     { code = revocationReason 3
                     , comment = Just "reason: retired\nsecond line"
                     }
                 ]
  it "ユーザIDのエスケープを戻して、失効を読む" do
    certificate <- firstCertificate
    -- 並び順はgpgが主のユーザIDを先にするので、作った順とは限らない。
    L.sort [(u.userId, u.revoked) | u <- certificate.userIds]
      `shouldBe` [ ("Colon: Name (comment\\with backslash) <colon@example.com>", False)
                 , ("Revoked Uid <revoked@example.com>", True)
                 , ("Test User <test@example.com>", False)
                 ]
  it "主のユーザIDを1つだけ読む" do
    -- 自己署名が同じ時刻なので、どれが主になるかはgpgの選び方による。
    certificate <- firstCertificate
    length [u | u <- certificate.userIds, u.primary, not u.revoked] `shouldBe` 1
  it "失効していないユーザIDの優先順位を読む" do
    certificate <- firstCertificate
    for_ [u | u <- certificate.userIds, not u.revoked] \u ->
      (null u.preferences.symmetric, u.preferences.features.modificationDetection)
        `shouldBe` (False, True)
  it "自分の鍵で作った署名を全て検証できる" do
    Loaded{keyring} <- getContext loaded
    let signatures =
          [ s
          | c <- keyring.certificates
          , s <-
              c.primaryKey.signatures
                <> concatMap (.signatures) c.userIds
                <> concatMap (.signatures) c.subkeys
          ]
    (null signatures, filter (/= Good) (fmap (.check) signatures)) `shouldBe` (False, [])
  it "RSAの鍵は曲線を持たず、有効期限の無い鍵は期限をnullにする" do
    Loaded{keyring} <- getContext loaded
    case keyring.certificates of
      [_, certificate] ->
        fmap
          (\k -> (k.algorithm, k.curve, k.length, isJust k.expires))
          (certificate.primaryKey : certificate.subkeys)
          `shouldBe` replicate 2 (publicKeyAlgorithm 1, Nothing, 3072, False)
      _ -> expectationFailure "証明書が2つではありません"
  it "鍵ではないファイルはgpgの失敗として伝える" do
    Loaded{generated} <- getContext loaded
    let notKey = takeDirectory generated.file </> "not-a-key.txt"
    writeBinaryFile notKey "not a key\n"
    result <- try (runSimpleNoLogEnv (readKeyring notKey))
    over _Left (\case GpgFailed args _ _ -> Just args; _ -> Nothing) result
      `shouldBe` Left (Just ["--import", notKey])
 where
  withLoaded :: (MonadThrow m, MonadUnliftIO m) => (Loaded -> m ()) -> m ()
  withLoaded action = withSystemTempDirectory "gpg-earendel-test" \home -> do
    generated <- generateKeyring home
    keyring <- runSimpleNoLogEnv (readKeyring generated.file)
    action Loaded{generated, keyring}
