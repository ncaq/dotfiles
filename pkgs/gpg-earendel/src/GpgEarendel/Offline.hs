-- | 主鍵の秘密鍵を置いている鍵束への操作。
--
-- 主鍵はUSBメモリのような普段は繋がないところの鍵束に置いている。
-- 環境変数の`GNUPGHOME`を書き換えずに、gpgとgpgconfの両方へ`--homedir`で渡す。
-- 普段の鍵束とそのagentには触らない。
--
-- 外から使うものだけをここから公開する。
--
-- - `GpgEarendel.Offline.Session`: 鍵束を使い始めて、使い終える
-- - `GpgEarendel.Offline.Key`: 使い始めた鍵束への、鍵の操作
-- - `GpgEarendel.Offline.Run`: gpgの呼び出し
-- - `GpgEarendel.Offline.Error`: 失敗
module GpgEarendel.Offline
  ( Offline
  , OfflineError (..)
  , withOffline
  , exportPublic
  , addSubkey
  , exportSecretSubkeys
  ) where

import GpgEarendel.Offline.Error (OfflineError (..))
import GpgEarendel.Offline.Key (addSubkey, exportPublic, exportSecretSubkeys)
import GpgEarendel.Offline.Session (Offline, withOffline)
