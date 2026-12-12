# frozen_string_literal: true

module Isureal
  # 不正な利用者をアプリ内で検知して BAN する Rack ミドルウェア。
  # 本番の isureal-guard（journal 経由で遅れて反応する）と同じ規則を、応答を返した直後にその場で判定する。
  # BAN は ip_bans に書くので、他のワーカーや他リージョンのアプリにも IPBanList の再読み込み（0.2 秒）で伝わる。
  class AbuseGuard
    # 種類 => [回数, 秒]: 同じ IP がこの秒数の間にこの回数失敗したら BAN する（isureal-guard と同じ値）
    RULES = {
      login: [10, 10.0],
      invalid_image: [2, 5.0],
      invalid_signature: [3, 5.0],
    }.freeze
    BAN_SECONDS = 120
    SWEEP_INTERVAL = 30.0

    def initialize(app, db:, ip_bans:)
      @app = app
      @db = db
      @ip_bans = ip_bans
      @mutex = Mutex.new
      @failures = {} # [kind, ip] => 失敗時刻（monotonic）の配列
      @next_sweep = monotonic_now + SWEEP_INTERVAL
    end

    def call(env)
      response = @app.call(env)
      kind = failure_kind(env, response[0])
      observe(kind, IPBan.extract_client_ip(env)) if kind
      response
    end

    private

    def failure_kind(env, status)
      case status
      when 401 then :login if env['sinatra.route'] == 'POST /api/auth/login'
      when 400 then :invalid_image if env['isureal.abuse'] == 'invalid_image'
      when 403 then :invalid_signature if env['isureal.abuse'] == 'invalid_signature'
      end
    end

    def observe(kind, ip)
      return if ip.empty?

      threshold, window = RULES.fetch(kind)
      now = monotonic_now
      reached = @mutex.synchronize do
        sweep(now)
        times = (@failures[[kind, ip]] ||= [])
        times << now
        times.shift while times.first <= now - window
        if times.length >= threshold
          @failures.delete([kind, ip])
          true
        end
      end
      ban(ip, kind) if reached
    end

    def ban(ip, kind)
      banned_until = @db.get_value!(<<~SQL, ip, BAN_SECONDS)
        INSERT INTO ip_bans (ip, banned_until)
        VALUES ($1, clock_timestamp() + make_interval(secs => $2))
        ON CONFLICT (ip) DO UPDATE SET banned_until = GREATEST(ip_bans.banned_until, EXCLUDED.banned_until)
        RETURNING banned_until
      SQL
      @ip_bans.add(ip, banned_until)
      Log.warn("banned ip=#{ip} reason=#{kind}")
    rescue StandardError => e
      Log.error('ban failed', "ip=#{ip} reason=#{kind}: #{e.message}")
    end

    # 失敗が止んだ IP の記録を捨てて、メモリが増え続けないようにする（@mutex の中で呼ぶ）
    def sweep(now)
      return if now < @next_sweep

      @next_sweep = now + SWEEP_INTERVAL
      @failures.delete_if { |(kind, _), times| times.last <= now - RULES.fetch(kind)[1] }
    end

    def monotonic_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
