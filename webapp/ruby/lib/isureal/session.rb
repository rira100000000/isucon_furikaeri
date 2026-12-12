# frozen_string_literal: true

require 'digest'
require 'securerandom'

module Isureal
  Session = Struct.new(:region, :token, :user_id, :token_hash, :created_at, keyword_init: true)

  class App
    def current_session = env['isureal.session']

    def session_from_header
      auth_header = env['HTTP_AUTHORIZATION']
      return nil if auth_header.nil? || auth_header.empty?

      unless auth_header.start_with?('Bearer ')
        Log.warn('Invalid authorization header format(not started with Bearer)')
        raise APIError.new(401, 'invalid_session')
      end

      token = auth_header.delete_prefix('Bearer ')
      token_hash = Digest::SHA256.hexdigest(token)
      cache = Isureal.session_cache
      if cache
        cached = cache.fetch(token_hash)
        return cached if cached

        generation = cache.generation
      end
      row = db.get(<<~SQL, token_hash)
        SELECT s.user_id, s.token_hash, s.created_at, u.region
        FROM login_sessions s JOIN users u ON u.id = s.user_id
        WHERE s.token_hash = $1
          AND s.active = true AND u.status = 'active'
      SQL
      return nil if row.nil?

      session = Session.new(**row).freeze
      # 自分のリージョンのセッションだけを入れる。リージョンを変えたユーザーは、元のリージョンのサーバ
      # （変更を処理したサーバ）ではその場で消され、移った先のサーバにはもともと入っていない
      cache&.store(session, generation) if session.region == config.region
      session
    end

    def session_middleware(auth_required)
      session = session_from_header
      raise APIError.new(401, 'invalid_session') if session.nil? && auth_required

      env['isureal.session'] = session
      yield
    end

    def invalidate_login_session(user_id, token_hash)
      db.transaction do |tx|
        tx.get_value!('SELECT id FROM users WHERE id = $1 FOR NO KEY UPDATE', user_id)
        tx.exec(<<~SQL, user_id, token_hash)
          UPDATE login_sessions
          SET active = false, invalidated_at = clock_timestamp(), reason = 'logout'
          WHERE user_id = $1 AND active = true AND token_hash = $2
        SQL
      end
      Isureal.session_cache&.invalidated_here(user_id)
    end

    # 2026-09-03: リファクタリング後にこの関数の利用がないようです。消すのはいかがでしょうか
    def create_login_session(user_id)
      db.transaction { |tx| create_login_session_tx(tx, user_id) }
    end

    def create_login_session_tx(tx, user_id)
      random_token = SecureRandom.uuid
      token_hash = Digest::SHA256.hexdigest(random_token)
      tx.get_value!("SELECT id FROM users WHERE id = $1 AND status = 'active' FOR NO KEY UPDATE", user_id)
      # 古いセッションの無効化と新しいセッションの作成を1文で行い、RETURNING で受け取る
      # （以前は UPDATE・INSERT・読み直しの3往復を、ユーザーの行ロックを持ったまま行っていた）
      row = tx.get!(<<~SQL, SecureRandom.uuid, user_id, token_hash)
        WITH replaced AS (
          UPDATE login_sessions
          SET active = false, invalidated_at = clock_timestamp(), reason = 'replaced'
          WHERE user_id = $2 AND active = true
        )
        INSERT INTO login_sessions (id, user_id, token_hash)
        VALUES ($1, $2, $3)
        RETURNING user_id, token_hash, created_at
      SQL
      session = Session.new(**row)
      session.token = random_token
      session
    end

    def get_login_session(db, session_id)
      Session.new(**db.get!('SELECT user_id, token_hash, created_at FROM login_sessions WHERE id = $1', session_id))
    end
  end
end
