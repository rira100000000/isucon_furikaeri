SET session_replication_role = replica;

BEGIN;

-- 画像の表（月ごとの分割）を最初にまとめてロックする。下の TRUNCATE が分割を 1 つずつロックしていくと、
-- アプリの画像の読み込み（複数の分割を一度にロックする）とデッドロックすることがあったため
LOCK TABLE image_objects IN ACCESS EXCLUSIVE MODE;

TRUNCATE ip_bans, login_sessions, administrator_sessions, friendships, friend_requests, follows, block_relations;

DELETE FROM notifications WHERE created_at > (SELECT created_at FROM initial_data_boundary);
DELETE FROM comments WHERE created_at > (SELECT created_at FROM initial_data_boundary);
DELETE FROM realmojis WHERE created_at > (SELECT created_at FROM initial_data_boundary);
DELETE FROM posts WHERE created_at > (SELECT created_at FROM initial_data_boundary);
DELETE FROM posting_windows WHERE created_at > (SELECT created_at FROM initial_data_boundary);
DO $$
DECLARE partition_name text;
BEGIN
  FOR partition_name IN
    SELECT c.relname FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
    WHERE i.inhparent = 'image_objects'::regclass
      AND c.relname > 'image_objects_' || to_char((SELECT created_at FROM initial_data_boundary) AT TIME ZONE 'UTC', 'YYYYMM')
  LOOP
    EXECUTE format('TRUNCATE %I', partition_name);
  END LOOP;
END $$;
DELETE FROM image_objects WHERE created_at > (SELECT created_at FROM initial_data_boundary);
DELETE FROM users WHERE created_at > (SELECT created_at FROM initial_data_boundary);

UPDATE users u
SET display_name = i.display_name, bio = i.bio, profile_image_id = i.profile_image_id, region = i.region,
    account_type = i.account_type, status = i.status, deleted_at = i.deleted_at, updated_at = i.updated_at
FROM initial_users i
WHERE u.id = i.id
  AND (u.display_name, u.bio, u.profile_image_id, u.region, u.account_type, u.status, u.deleted_at, u.updated_at)
      IS DISTINCT FROM (i.display_name, i.bio, i.profile_image_id, i.region, i.account_type, i.status, i.deleted_at, i.updated_at);

INSERT INTO friend_requests (id, requester_id, recipient_id, status, created_at, updated_at)
SELECT id, requester_id, recipient_id, status, created_at, updated_at FROM initial_friend_requests;
INSERT INTO friendships (id, user_low_id, user_high_id, source_request_id, created_at, updated_at)
SELECT id, user_low_id, user_high_id, source_request_id, created_at, updated_at FROM initial_friendships;
INSERT INTO follows (id, follower_id, followee_id, created_at, updated_at)
SELECT id, follower_id, followee_id, created_at, updated_at FROM initial_follows;
INSERT INTO block_relations (id, blocker_id, blocked_id, created_at)
SELECT id, blocker_id, blocked_id, created_at FROM initial_block_relations;

-- username の一意性をインデックスで保証する（登録時の LOCK TABLE users をやめたため）。既存の DB にも初期化時に作る
DO $$ BEGIN IF to_regclass('public.users_username_key') IS NULL THEN EXECUTE $ddl$CREATE UNIQUE INDEX users_username_key ON users(username)$ddl$; END IF; END $$;
-- 画像の閲覧可否チェック用（GET /api/images/:id が posts / realmojis を全件走査しないように）
DO $$ BEGIN IF to_regclass('public.posts_image_id_active') IS NULL THEN EXECUTE $ddl$CREATE INDEX posts_image_id_active ON posts(image_id) WHERE deleted_at IS NULL$ddl$; END IF; END $$;
DO $$ BEGIN IF to_regclass('public.realmojis_image_id_active') IS NULL THEN EXECUTE $ddl$CREATE INDEX realmojis_image_id_active ON realmojis(image_id) WHERE replaced_at IS NULL AND deleted_at IS NULL$ddl$; END IF; END $$;
-- 画像 URL の署名の事前計算（SignatureStore）。exp ごとに (画像, 署名) を持つ
CREATE TABLE IF NOT EXISTS image_signatures (
  seq bigserial UNIQUE,
  image_id text NOT NULL,
  exp bigint NOT NULL,
  sig text NOT NULL,
  PRIMARY KEY (image_id, exp)
);
-- 通知の外部キーを外す（001-schema.sql の notifications を参照）
-- 変更済みなら ALTER TABLE を実行しない（実行すると表全体をロックし、アプリの問い合わせとデッドロックしうる）
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'notifications_user_id_fkey') THEN
    ALTER TABLE notifications DROP CONSTRAINT notifications_user_id_fkey;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'notifications_posting_window_id_fkey') THEN
    ALTER TABLE notifications DROP CONSTRAINT notifications_posting_window_id_fkey;
  END IF;
END $$;
-- ユーザー検索の一覧キャッシュ（UserDirectory）用。username・display_name・status が変わるたびに番号を振り直し、
-- 各プロセスは前回より後の番号の行だけを読んで手元の一覧を更新する
CREATE SEQUENCE IF NOT EXISTS users_search_seq;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'users'::regclass AND attname = 'search_seq' AND NOT attisdropped) THEN
    ALTER TABLE users ADD COLUMN search_seq bigint;
  END IF;
END $$;
DO $$ BEGIN IF to_regclass('public.users_search_seq_idx') IS NULL THEN EXECUTE $ddl$CREATE INDEX users_search_seq_idx ON users(search_seq)$ddl$; END IF; END $$;
CREATE OR REPLACE FUNCTION users_bump_search_seq() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.search_seq := nextval('users_search_seq');
  RETURN NEW;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'users_bump_search_seq') THEN
    CREATE TRIGGER users_bump_search_seq BEFORE INSERT OR UPDATE OF username, display_name, status ON users
      FOR EACH ROW EXECUTE FUNCTION users_bump_search_seq();
  END IF;
END $$;
-- セッションのキャッシュ（SessionCache）への無効化の通知。セッションが無効になったときと、
-- ユーザーの状態・リージョンが変わったときに、ユーザー ID を NOTIFY する（コミット時に届く）
CREATE OR REPLACE FUNCTION notify_session_invalidation_by_session() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_notify('session_invalidation', NEW.user_id);
  RETURN NULL;
END $$;
CREATE OR REPLACE FUNCTION notify_session_invalidation_by_user() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_notify('session_invalidation', NEW.id);
  RETURN NULL;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'login_sessions_notify_invalidation') THEN
    CREATE TRIGGER login_sessions_notify_invalidation AFTER UPDATE OF active ON login_sessions
      FOR EACH ROW WHEN (OLD.active AND NOT NEW.active) EXECUTE FUNCTION notify_session_invalidation_by_session();
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'users_notify_session_invalidation') THEN
    CREATE TRIGGER users_notify_session_invalidation AFTER UPDATE OF status, region ON users
      FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status OR OLD.region IS DISTINCT FROM NEW.region)
      EXECUTE FUNCTION notify_session_invalidation_by_user();
  END IF;
END $$;
-- 全件走査になっていた検索用
DO $$ BEGIN IF to_regclass('public.image_objects_created_at_id') IS NULL THEN EXECUTE $ddl$CREATE INDEX image_objects_created_at_id ON image_objects(created_at, id)$ddl$; END IF; END $$; -- 署名の事前計算の続き読み
DO $$ BEGIN IF to_regclass('public.friendships_user_high_id') IS NULL THEN EXECUTE $ddl$CREATE INDEX friendships_user_high_id ON friendships(user_high_id)$ddl$; END IF; END $$; -- 友達一覧（user_low_id = $1 OR user_high_id = $1）の後半側
DO $$ BEGIN IF to_regclass('public.friend_requests_recipient_pending') IS NULL THEN EXECUTE $ddl$CREATE INDEX friend_requests_recipient_pending ON friend_requests(recipient_id) WHERE status = 'pending'$ddl$; END IF; END $$; -- 受信中の申請一覧・保留中の申請の確認
DO $$ BEGIN IF to_regclass('public.friend_requests_requester_pending') IS NULL THEN EXECUTE $ddl$CREATE INDEX friend_requests_requester_pending ON friend_requests(requester_id) WHERE status = 'pending'$ddl$; END IF; END $$; -- 送信中の申請一覧・保留中の申請の確認
DO $$ BEGIN IF to_regclass('public.login_sessions_token_hash') IS NULL THEN EXECUTE $ddl$CREATE INDEX login_sessions_token_hash ON login_sessions(token_hash)$ddl$; END IF; END $$; -- 全リクエストのセッション確認
DO $$ BEGIN IF to_regclass('public.login_sessions_user_id_active') IS NULL THEN EXECUTE $ddl$CREATE INDEX login_sessions_user_id_active ON login_sessions(user_id) WHERE active$ddl$; END IF; END $$; -- ログイン・ログアウト・退会時の無効化

-- 初期化での users の書き換えはトリガーが動かない（session_replication_role = replica）ので、全員に番号を振り直す
UPDATE users SET search_seq = nextval('users_search_seq');

COMMIT;

-- 初期化でセッションを消したので、各プロセスのセッションのキャッシュを全部消させる
SELECT pg_notify('session_invalidation', '*');
