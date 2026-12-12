DROP TABLE IF EXISTS
  ip_bans,
  notifications,
  comments,
  realmojis,
  friend_requests,
  posts,
  posting_windows,
  app_settings,
  worker_jobs,
  idempotency_records,
  block_relations,
  follows,
  friendships,
  administrator_sessions,
  login_sessions,
  administrators,
  users,
  image_objects,
  image_signatures;

-- [作問] 画像情報
-- [作問] usernameも当然UniqueだがIndex貼っていないので気を付けること
-- [作問] ログインにはsecretKeyを使う。secret_key_hashはサーバーで生成されたsecretKeyをSHA256ハッシュしたもの。

-- 2026-09-01: 画像をDBにおかないと、別のサーバーからデータを返却したときに404になってしまう。ファイル配置に変更して障害になってしまったので注意。ここは決して変更しないこと。
CREATE TABLE image_objects (
  id varchar(36) NOT NULL,
  owner_user_id varchar(36) NOT NULL,
  data bytea NOT NULL,
  -- like: image/jpeg, image/png
  media_type text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (id, created_at)
) PARTITION BY RANGE (created_at);
CREATE TABLE image_objects_202409 PARTITION OF image_objects FOR VALUES FROM ('2024-09-01 00:00:00+00') TO ('2024-10-01 00:00:00+00');
CREATE TABLE image_objects_202410 PARTITION OF image_objects FOR VALUES FROM ('2024-10-01 00:00:00+00') TO ('2024-11-01 00:00:00+00');
CREATE TABLE image_objects_202411 PARTITION OF image_objects FOR VALUES FROM ('2024-11-01 00:00:00+00') TO ('2024-12-01 00:00:00+00');
CREATE TABLE image_objects_202412 PARTITION OF image_objects FOR VALUES FROM ('2024-12-01 00:00:00+00') TO ('2025-01-01 00:00:00+00');
CREATE TABLE image_objects_202501 PARTITION OF image_objects FOR VALUES FROM ('2025-01-01 00:00:00+00') TO ('2025-02-01 00:00:00+00');
CREATE TABLE image_objects_202502 PARTITION OF image_objects FOR VALUES FROM ('2025-02-01 00:00:00+00') TO ('2025-03-01 00:00:00+00');
CREATE TABLE image_objects_202503 PARTITION OF image_objects FOR VALUES FROM ('2025-03-01 00:00:00+00') TO ('2025-04-01 00:00:00+00');
CREATE TABLE image_objects_202504 PARTITION OF image_objects FOR VALUES FROM ('2025-04-01 00:00:00+00') TO ('2025-05-01 00:00:00+00');
CREATE TABLE image_objects_202505 PARTITION OF image_objects FOR VALUES FROM ('2025-05-01 00:00:00+00') TO ('2025-06-01 00:00:00+00');
CREATE TABLE image_objects_202506 PARTITION OF image_objects FOR VALUES FROM ('2025-06-01 00:00:00+00') TO ('2025-07-01 00:00:00+00');
CREATE TABLE image_objects_202507 PARTITION OF image_objects FOR VALUES FROM ('2025-07-01 00:00:00+00') TO ('2025-08-01 00:00:00+00');
CREATE TABLE image_objects_202508 PARTITION OF image_objects FOR VALUES FROM ('2025-08-01 00:00:00+00') TO ('2025-09-01 00:00:00+00');
CREATE TABLE image_objects_202509 PARTITION OF image_objects FOR VALUES FROM ('2025-09-01 00:00:00+00') TO ('2025-10-01 00:00:00+00');
CREATE TABLE image_objects_202510 PARTITION OF image_objects FOR VALUES FROM ('2025-10-01 00:00:00+00') TO ('2025-11-01 00:00:00+00');
CREATE TABLE image_objects_202511 PARTITION OF image_objects FOR VALUES FROM ('2025-11-01 00:00:00+00') TO ('2025-12-01 00:00:00+00');
CREATE TABLE image_objects_202512 PARTITION OF image_objects FOR VALUES FROM ('2025-12-01 00:00:00+00') TO ('2026-01-01 00:00:00+00');
CREATE TABLE image_objects_202601 PARTITION OF image_objects FOR VALUES FROM ('2026-01-01 00:00:00+00') TO ('2026-02-01 00:00:00+00');
CREATE TABLE image_objects_202602 PARTITION OF image_objects FOR VALUES FROM ('2026-02-01 00:00:00+00') TO ('2026-03-01 00:00:00+00');
CREATE TABLE image_objects_202603 PARTITION OF image_objects FOR VALUES FROM ('2026-03-01 00:00:00+00') TO ('2026-04-01 00:00:00+00');
CREATE TABLE image_objects_202604 PARTITION OF image_objects FOR VALUES FROM ('2026-04-01 00:00:00+00') TO ('2026-05-01 00:00:00+00');
CREATE TABLE image_objects_202605 PARTITION OF image_objects FOR VALUES FROM ('2026-05-01 00:00:00+00') TO ('2026-06-01 00:00:00+00');
CREATE TABLE image_objects_202606 PARTITION OF image_objects FOR VALUES FROM ('2026-06-01 00:00:00+00') TO ('2026-07-01 00:00:00+00');
CREATE TABLE image_objects_202607 PARTITION OF image_objects FOR VALUES FROM ('2026-07-01 00:00:00+00') TO ('2026-08-01 00:00:00+00');
CREATE TABLE image_objects_202608 PARTITION OF image_objects FOR VALUES FROM ('2026-08-01 00:00:00+00') TO ('2026-09-01 00:00:00+00');
CREATE TABLE image_objects_202609 PARTITION OF image_objects FOR VALUES FROM ('2026-09-01 00:00:00+00') TO ('2026-10-01 00:00:00+00');
CREATE TABLE image_objects_202610 PARTITION OF image_objects FOR VALUES FROM ('2026-10-01 00:00:00+00') TO ('2026-10-28 06:00:00+00');
CREATE TABLE image_objects_20261028 PARTITION OF image_objects FOR VALUES FROM ('2026-10-28 06:00:00+00') TO ('2026-11-01 00:00:00+00');
CREATE TABLE image_objects_202611 PARTITION OF image_objects FOR VALUES FROM ('2026-11-01 00:00:00+00') TO ('2026-12-01 00:00:00+00');
CREATE TABLE image_objects_202612 PARTITION OF image_objects FOR VALUES FROM ('2026-12-01 00:00:00+00') TO ('2027-01-01 00:00:00+00');
CREATE TABLE image_objects_202701 PARTITION OF image_objects FOR VALUES FROM ('2027-01-01 00:00:00+00') TO ('2027-02-01 00:00:00+00');
CREATE TABLE image_objects_202702 PARTITION OF image_objects FOR VALUES FROM ('2027-02-01 00:00:00+00') TO ('2027-03-01 00:00:00+00');
CREATE TABLE image_objects_202703 PARTITION OF image_objects FOR VALUES FROM ('2027-03-01 00:00:00+00') TO ('2027-04-01 00:00:00+00');
CREATE TABLE image_objects_202704 PARTITION OF image_objects FOR VALUES FROM ('2027-04-01 00:00:00+00') TO ('2027-05-01 00:00:00+00');
CREATE TABLE image_objects_202705 PARTITION OF image_objects FOR VALUES FROM ('2027-05-01 00:00:00+00') TO ('2027-06-01 00:00:00+00');
CREATE TABLE image_objects_202706 PARTITION OF image_objects FOR VALUES FROM ('2027-06-01 00:00:00+00') TO ('2027-07-01 00:00:00+00');
CREATE TABLE image_objects_default PARTITION OF image_objects DEFAULT;

-- [作問] ユーザーの情報
-- [作問] usernameも当然UniqueだがIndex貼っていないので気を付けること
-- [作問] ログインにはsecretKeyを使う。secret_key_hashはサーバーで生成されたsecretKeyをSHA256ハッシュしたもの。
CREATE TABLE users (
  id varchar(36) PRIMARY KEY,
  username varchar(64) NOT NULL,
  secret_key_hash text NOT NULL,
  display_name text NOT NULL,
  bio text NOT NULL DEFAULT '',
  profile_image_id varchar(36),
  -- america/europe/asia
  region text NOT NULL,
  -- regular/certified_public
  account_type text NOT NULL DEFAULT 'regular',
  -- active/deleted
  status text NOT NULL DEFAULT 'active',
  deleted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX users_username_key ON users(username);
ALTER TABLE image_objects ADD CONSTRAINT image_objects_owner_fk FOREIGN KEY (owner_user_id) REFERENCES users(id) ON DELETE RESTRICT;

-- 2026-09-10 管理者を消す時のオペレーションはどうすればよいですか？
-- 2026-09-13 消すことは想定されていません
CREATE TABLE administrators (
  id varchar(36) PRIMARY KEY,
  username varchar(64) NOT NULL,
  password_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

-- [作問] ログインしているユーザーのセッション情報。1ユーザーは1ログインのみ有効
-- [作問] idは特に意味なし。user_idはユーザー情報。ユーザー毎に1つしかログインできない
-- [作問] token_hashはサーバーで生成されたトークンをSHA256ハッシュしたもの。  
-- [作問] activeはログイン中かどうか。
-- [作問] 他はFlavor。特に使われていない
-- [作問] token_hashにはINDEXがなく、Unique制約もないため、アプリ側でUniqueであることを保証すること。ユーザー単位に1ログインも同じく
-- [作問] ベンチマークは出来ればこれを検証したい
CREATE TABLE login_sessions (
  id varchar(36) PRIMARY KEY,
  user_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  token_hash text NOT NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  invalidated_at timestamptz,
  reason text
);

CREATE TABLE administrator_sessions (
  id varchar(36) PRIMARY KEY,
  administrator_id varchar(36) NOT NULL REFERENCES administrators(id) ON DELETE RESTRICT,
  token_hash text NOT NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  invalidated_at timestamptz
);

CREATE TABLE friendships (
  id varchar(36) PRIMARY KEY,
  user_low_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  user_high_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  source_request_id varchar(36),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(user_low_id,user_high_id)
);

CREATE TABLE follows (
  id varchar(36) PRIMARY KEY,
  follower_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  followee_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(follower_id,followee_id)
);

CREATE TABLE block_relations (
  id varchar(36) PRIMARY KEY,
  blocker_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  blocked_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(blocker_id,blocked_id)
);

-- [作問] ある論理日付での投稿となる期間を表すWindow
CREATE TABLE posting_windows (
  id varchar(36) PRIMARY KEY,
  region text NOT NULL,
  local_date date NOT NULL,
  starts_at timestamptz NOT NULL,
  on_time_deadline timestamptz NOT NULL,
  ended_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(region,local_date)
);
CREATE UNIQUE INDEX posting_windows_one_active_region ON posting_windows(region) WHERE ended_at IS NULL;

CREATE TABLE posts (
  id varchar(36) PRIMARY KEY,
  author_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  posting_window_id varchar(36) NOT NULL REFERENCES posting_windows(id) ON DELETE RESTRICT,
  image_id varchar(36) NOT NULL,
  caption text NOT NULL DEFAULT '',
  visibility text NOT NULL,
  location_kind text NOT NULL,
  latitude numeric,
  longitude numeric,
  locality text,
  posted_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  deleted_at timestamptz
);
CREATE INDEX posts_author_id ON posts(author_id);
CREATE INDEX posts_posting_window_id ON posts(posting_window_id);
-- 画像の閲覧可否チェック（GET /api/images/:id）で、画像を使う投稿・RealMoji を引くため
CREATE INDEX posts_image_id_active ON posts(image_id) WHERE deleted_at IS NULL;

CREATE TABLE friend_requests (
  id varchar(36) PRIMARY KEY,
  requester_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  recipient_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  status text NOT NULL,
  created_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL
);

CREATE TABLE realmojis (
  id varchar(36) PRIMARY KEY,
  post_id varchar(36) NOT NULL REFERENCES posts(id) ON DELETE RESTRICT,
  reactor_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  image_id varchar(36) NOT NULL,
  reaction_type text NOT NULL,
  created_at timestamptz NOT NULL,
  replaced_at timestamptz,
  deleted_at timestamptz
);
CREATE UNIQUE INDEX realmojis_one_active ON realmojis(post_id,reactor_id) WHERE replaced_at IS NULL AND deleted_at IS NULL;
CREATE INDEX realmojis_post_id ON realmojis(post_id);
CREATE INDEX realmojis_image_id_active ON realmojis(image_id) WHERE replaced_at IS NULL AND deleted_at IS NULL;
-- 画像 URL の署名の事前計算（SignatureStore）。exp ごとに (画像, 署名) を持つ
CREATE TABLE IF NOT EXISTS image_signatures (
  seq bigserial UNIQUE,
  image_id text NOT NULL,
  exp bigint NOT NULL,
  sig text NOT NULL,
  PRIMARY KEY (image_id, exp)
);
-- ユーザー検索の一覧キャッシュ（UserDirectory）用。username・display_name・status が変わるたびに番号を振り直し、
-- 各プロセスは前回より後の番号の行だけを読んで手元の一覧を更新する
CREATE SEQUENCE IF NOT EXISTS users_search_seq;
ALTER TABLE users ADD COLUMN IF NOT EXISTS search_seq bigint;
CREATE INDEX IF NOT EXISTS users_search_seq_idx ON users(search_seq);
CREATE OR REPLACE FUNCTION users_bump_search_seq() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.search_seq := nextval('users_search_seq');
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS users_bump_search_seq ON users;
CREATE TRIGGER users_bump_search_seq BEFORE INSERT OR UPDATE OF username, display_name, status ON users
  FOR EACH ROW EXECUTE FUNCTION users_bump_search_seq();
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
CREATE INDEX image_objects_created_at_id ON image_objects(created_at, id); -- 署名の事前計算の続き読み
CREATE INDEX friendships_user_high_id ON friendships(user_high_id); -- 友達一覧（user_low_id = $1 OR user_high_id = $1）の後半側
CREATE INDEX friend_requests_recipient_pending ON friend_requests(recipient_id) WHERE status = 'pending'; -- 受信中の申請一覧・保留中の申請の確認
CREATE INDEX friend_requests_requester_pending ON friend_requests(requester_id) WHERE status = 'pending'; -- 送信中の申請一覧・保留中の申請の確認
CREATE INDEX login_sessions_token_hash ON login_sessions(token_hash); -- 全リクエストのセッション確認
CREATE INDEX login_sessions_user_id_active ON login_sessions(user_id) WHERE active; -- ログイン・ログアウト・退会時の無効化

CREATE TABLE comments (
  id varchar(36) PRIMARY KEY,
  post_id varchar(36) NOT NULL REFERENCES posts(id) ON DELETE RESTRICT,
  author_id varchar(36) NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  body text NOT NULL,
  created_at timestamptz NOT NULL,
  deleted_at timestamptz
);
CREATE INDEX comments_post_id ON comments(post_id);

-- 外部キーは付けない。通知は投稿期間を開く文で「作った投稿期間」と「有効なユーザー」から作るので必ず存在し、
-- ユーザーと投稿期間は削除されない。1 回に全ユーザー分（約 1100 件）作るので、外部キーの確認が処理時間の 7 割を占めていた
CREATE TABLE notifications (
  id varchar(36) PRIMARY KEY,
  user_id varchar(36) NOT NULL,
  posting_window_id varchar(36) NOT NULL,
  created_at timestamptz NOT NULL,
  UNIQUE(user_id,posting_window_id)
);

CREATE TABLE ip_bans (
  ip text PRIMARY KEY,
  banned_until timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
