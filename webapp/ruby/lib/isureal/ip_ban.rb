# frozen_string_literal: true

module Isureal
  class IPBanList
    RELOAD_INTERVAL = 0.2

    Snapshot = Data.define(:loaded_at, :bans)

    def initialize
      @reloading = Mutex.new
      @snapshot = nil
    end

    def banned?(db, ip)
      snapshot = @snapshot
      if (snapshot.nil? || monotonic_now - snapshot.loaded_at >= RELOAD_INTERVAL) && @reloading.try_lock
        begin
          snapshot = @snapshot = load_ip_bans(db)
        ensure
          @reloading.unlock
        end
      end
      return false if snapshot.nil?

      banned_until = snapshot.bans[ip]
      !banned_until.nil? && Time.now < banned_until
    end

    # アプリ内で BAN したとき、次の再読み込みを待たずにこのプロセスで即座に効かせる
    def add(ip, banned_until)
      snapshot = @snapshot || Snapshot.new(loaded_at: monotonic_now, bans: {})
      @snapshot = snapshot.with(bans: snapshot.bans.merge(ip => banned_until))
    end

    private

    def load_ip_bans(db)
      rows = db.select('SELECT ip, banned_until FROM ip_bans WHERE banned_until > clock_timestamp()')
      Snapshot.new(loaded_at: monotonic_now, bans: rows.to_h { |row| [row[:ip], row[:banned_until]] })
    end

    def monotonic_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # BAN 中の IP を Rack の一番外側で弾く。Sinatra・アクションログを通さないので、
  # 不正な利用者が送り続ける要求を最小の CPU で返せる（応答は App の before フィルタと同じ 403 ip_banned）
  class IPBanFilter
    BODY = Response.encode_json({ error: 'ip_banned' }).freeze

    def initialize(app, db:, ip_bans:)
      @app = app
      @db = db
      @ip_bans = ip_bans
    end

    def call(env)
      if @ip_bans.banned?(@db, IPBan.extract_client_ip(env))
        return [403, { 'content-type' => 'application/json', 'content-length' => BODY.bytesize.to_s }, [BODY]]
      end

      @app.call(env)
    end
  end

  module IPBan
    def self.extract_client_ip(env)
      ip = env['HTTP_X_CLIENT_IP']
      ip = env['REMOTE_ADDR'] if ip.nil? || ip.empty?
      (ip || '').dup.force_encoding(Encoding::UTF_8).scrub
    end
  end

  class App
    def ip_ban_middleware
      raise APIError.new(403, 'ip_banned') if ip_bans.banned?(db, real_ip)
    end

    def real_ip = IPBan.extract_client_ip(env)
  end
end
