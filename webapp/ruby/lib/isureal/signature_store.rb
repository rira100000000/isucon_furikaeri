# frozen_string_literal: true

module Isureal
  # 画像 URL の署名を、CPU が空いているサーバ（europe1・america1）で前もって計算し、
  # DB の image_signatures を通して全サーバに配る。
  #
  # - 計算役（ISUREAL_SIG_PRECOMPUTE="<担当番号>/<担当数>"）: 現在と次の exp について、
  #   まだ署名のない画像を担当分だけ計算して書き込む。exp は 1 時間単位なので、
  #   全画像を計算し直すのは 1 時間に 1 回で済む
  # - 全サーバ: 書き込まれた署名を定期的に読み込み、ImageSignature の手元の表に入れる
  #
  # 画像の持ち主と持ち主の鍵（secret_key_hash）は変わらないので、(画像, exp) だけで署名が決まる。
  class SignatureStore
    LOAD_INTERVAL = 2
    LOAD_BATCH = 20_000
    IMAGE_LOAD_BATCH = 2000
    COMPUTE_BATCH = 500
    COMPUTE_IDLE = 10
    ERROR_BACKOFF = 1

    # 担当分の画像を (作成時刻, ID) の順に、前回の続きから読む。image_objects は作成時刻で
    # パーティション分割されているので、続きの位置より前のパーティションは読まない。
    # 計算済み（done）の画像は飛ばす（プロセスを起動し直したときに全画像を計算し直さないため）
    NEXT_IMAGES_SQL = <<~SQL
      SELECT i.id, i.created_at::text AS created_at, u.secret_key_hash,
        EXISTS(SELECT 1 FROM image_signatures s WHERE s.image_id = i.id AND s.exp = $6) AS done
      FROM image_objects i JOIN users u ON u.id = i.owner_user_id
      WHERE (i.created_at, i.id) > ($1::timestamptz, $2)
        -- 行の比較では分割を絞り込めないので、作成時刻の下限を別に書いて古い分割を読まないようにする
        AND i.created_at >= $1::timestamptz
        AND (hashtext(i.id) & 2147483647) % $3 = $4
      ORDER BY i.created_at, i.id
      LIMIT $5
    SQL

    # 画像（1〜2KB）を作成時刻の順に続きから読み、App.image_cache に入れる。
    # 画像の中身・持ち主・持ち主の鍵は変わらないので、画像の取得は DB を引かずに済む
    NEXT_IMAGE_OBJECTS_SQL = <<~SQL
      SELECT i.id, i.created_at::text AS created_at, i.owner_user_id, i.media_type, i.data, u.secret_key_hash
      FROM image_objects i JOIN users u ON u.id = i.owner_user_id
      WHERE (i.created_at, i.id) > ($1::timestamptz, $2)
        -- 行の比較では分割を絞り込めないので、作成時刻の下限を別に書いて古い分割を読まないようにする
        AND i.created_at >= $1::timestamptz
      ORDER BY i.created_at, i.id
      LIMIT $3
    SQL

    INSERT_SQL = <<~SQL
      INSERT INTO image_signatures (image_id, exp, sig)
      SELECT image_id, $2, sig FROM unnest($1::text[], $3::text[]) AS t(image_id, sig)
      ON CONFLICT DO NOTHING
    SQL

    def initialize(db, config:, precompute: ENV.fetch('ISUREAL_SIG_PRECOMPUTE', ''))
      @db = db
      @config = config
      @part, @parts = precompute.split('/', 2).map { |v| Integer(v) } if precompute.match?(%r{\A\d+/\d+\z})
      @cursors = {}
      @mutex = Mutex.new
      @pid = nil
    end

    # Puma のワーカーごと（fork 後のプロセスごと）にスレッドを起こす
    def ensure_started
      return if @pid == Process.pid

      @mutex.synchronize do
        return if @pid == Process.pid

        @pid = Process.pid
        Thread.new { run_loop('load signatures') { load_new } }
        Thread.new { run_loop('preload images') { load_images } } if ENV.fetch('ISUREAL_PRELOAD_IMAGES', '1') == '1'
        Thread.new { run_loop('precompute signatures') { precompute } } if @parts
      end
    end

    private

    # ブロックは次に待つ秒数を返す（0 ならすぐ続ける）
    def run_loop(name)
      loop do
        begin
          wait = yield
          sleep wait if wait.positive?
        rescue StandardError => e
          Log.error("failed to #{name}", e.message)
          sleep ERROR_BACKOFF
        end
      end
    end

    # 新しく書き込まれた署名を読み込む
    def load_new
      @last_seq ||= 0
      ImageSignature.prune_precomputed(Time.now.to_i)
      rows = @db.select('SELECT seq, image_id, exp, sig FROM image_signatures WHERE seq > $1 AND exp > $2 ORDER BY seq LIMIT $3',
                        @last_seq, Time.now.to_i, LOAD_BATCH)
      rows.each do |row|
        sig = ImageSignature.decode(row[:sig])
        ImageSignature.store_precomputed(Integer(row[:exp]), row[:image_id], sig) if sig
      end
      @last_seq = Integer(rows.last[:seq]) unless rows.empty?
      rows.size < LOAD_BATCH ? LOAD_INTERVAL : 0
    end

    def load_images
      @image_cursor ||= ['-infinity', '']
      rows = @db.select(NEXT_IMAGE_OBJECTS_SQL, @image_cursor[0], @image_cursor[1], IMAGE_LOAD_BATCH)
      rows.each do |row|
        image = App::CachedImage.new(row[:owner_user_id], ImageSignature.signing_key(row[:secret_key_hash]),
                                     row[:media_type], row[:data]).freeze
        App.store_cached_image(row[:id], image)
      end
      @image_cursor = [rows.last[:created_at], rows.last[:id]] unless rows.empty?
      rows.size < IMAGE_LOAD_BATCH ? LOAD_INTERVAL : 0
    end

    # 担当分の署名を 1 まとまり計算する。同じサーバの Puma ワーカーのうち、
    # 担当のロック（専用の接続のセッションロック）を取れた 1 つだけが計算する
    def precompute
      @compute_db ||= Database.new(@config.database_options, size: 1)
      return COMPUTE_IDLE unless @compute_db.get_value('SELECT pg_try_advisory_lock(hashtext($1))', "image_signatures:#{@part}")

      exp = ImageSignature.current_exp
      @cursors.delete_if { |target, _| target < exp }
      done = [exp, exp + ImageSignature::IMAGE_URL_EXP_GRANULARITY].sum { |target| precompute_batch(target) }
      if done.zero? && (@pruned_at || 0) < Time.now.to_i - 600
        @compute_db.exec('DELETE FROM image_signatures WHERE exp <= $1', Time.now.to_i)
        @pruned_at = Time.now.to_i
      end
      done.zero? ? COMPUTE_IDLE : 0
    end

    # exp について、前回の続きの画像を計算して書き込む（書き込み済みなら何もしない）
    def precompute_batch(exp)
      cursor = @cursors[exp] ||= ['-infinity', '']
      rows = @compute_db.select(NEXT_IMAGES_SQL, cursor[0], cursor[1], @parts, @part, COMPUTE_BATCH, exp)
      return 0 if rows.empty?

      @cursors[exp] = [rows.last[:created_at], rows.last[:id]]
      ids = []
      sigs = []
      rows.each do |row|
        next if row[:done]

        ids << row[:id]
        key = ImageSignature.signing_key(row[:secret_key_hash])
        sigs << ImageSignature.encode(ImageSignature.signature(key, row[:id], exp))
      end
      @compute_db.exec(INSERT_SQL, Isureal.pg_text_array(ids), exp, Isureal.pg_text_array(sigs)) unless ids.empty?
      rows.size
    end

  end
end
