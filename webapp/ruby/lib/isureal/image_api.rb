# frozen_string_literal: true

require 'openssl'

module Isureal
  class App
    GET_IMAGE_REQUEST = {
      image_id: { param: 'imageId' },
      exp: { query: 'exp' },
      sig: { query: 'sig' },
    }.freeze

    INT64_RANGE = (-(2**63)...(2**63))

    def parse_image_exp(value)
      return nil unless value.match?(/\A[+-]?\d+\z/)

      exp = value.to_i
      exp.to_s == value && INT64_RANGE.cover?(exp) ? exp : nil
    end

    CachedImage = Struct.new(:owner_user_id, :key, :media_type, :data)
    IMAGE_CACHE_LIMIT = 100_000 # 画像は 1〜2KB なので、上限まで入っても 200MB 程度
    @image_cache = {}
    @image_cache_mutex = Mutex.new
    class << self
      attr_reader :image_cache, :image_cache_mutex
    end

    IMAGE_LIVE_SQL = <<~SQL
      SELECT true FROM users u
      WHERE u.id = $2 AND u.status = 'active' AND (
        u.profile_image_id = $1
        OR EXISTS (
          SELECT 1 FROM posts p
          WHERE p.image_id = $1 AND p.author_id = u.id AND p.deleted_at IS NULL
        )
        OR EXISTS (
          SELECT 1 FROM realmojis r
          JOIN posts p ON p.id = r.post_id AND p.deleted_at IS NULL
          JOIN users author ON author.id = p.author_id AND author.status = 'active'
          WHERE r.image_id = $1 AND r.reactor_id = u.id AND r.replaced_at IS NULL AND r.deleted_at IS NULL
        )
      )
    SQL

    def cached_image(image_id)
      cache = App.image_cache
      image = cache[image_id]
      return image if image

      # 読み込み前の画像はほとんどが走行中に作られたものなので、まず直近の分割だけを探す
      # （ID だけで探すと月ごとの分割を全部見るため）
      row = db.get(<<~SQL, image_id) || db.get(<<~SQL2, image_id)
        SELECT i.owner_user_id, i.media_type, i.data, u.secret_key_hash
        FROM image_objects i JOIN users u ON u.id = i.owner_user_id
        WHERE i.id = $1 AND i.created_at > now() - interval '2 days'
      SQL
        SELECT i.owner_user_id, i.media_type, i.data, u.secret_key_hash
        FROM image_objects i JOIN users u ON u.id = i.owner_user_id
        WHERE i.id = $1
      SQL2
      return nil if row.nil?

      image = CachedImage.new(row[:owner_user_id], ImageSignature.signing_key(row[:secret_key_hash]), row[:media_type], row[:data]).freeze
      App.store_cached_image(image_id, image)
    end

    def self.store_cached_image(image_id, image)
      image_cache_mutex.synchronize do
        image_cache.clear if image_cache.size >= IMAGE_CACHE_LIMIT
        image_cache[image_id] = image
      end
    end

    def get_image_handler
      headers['cache-control'] = 'no-store'
      input = begin
        bind(GET_IMAGE_REQUEST)
      rescue HTTPError
        raise APIError.new(403, 'image_forbidden')
      end
      query, error = Bind.parse_query(request.query_string)
      if error || query.fetch('exp', []).length != 1 || query.fetch('sig', []).length != 1
        raise APIError.new(403, 'image_forbidden')
      end

      exp = parse_image_exp(input[:exp])
      raise APIError.new(403, 'image_forbidden') if exp.nil? || exp <= Time.now.to_i

      sig = ImageSignature.decode(input[:sig])
      raise APIError.new(403, 'image_forbidden') if sig.nil? || sig.bytesize != 32

      # 画像の中身・持ち主・持ち主の鍵は変わらないので、プロセス内にキャッシュする。
    # SignatureStore が起動時に全画像を読み込み、その後も新しい画像を足していく（ここで DB を引くのはその前に来たときだけ）
      image = cached_image(input[:image_id])
      raise APIError.new(403, 'image_forbidden') if image.nil?

      unless OpenSSL.fixed_length_secure_compare(sig, ImageSignature.cached_signature(image.key, input[:image_id], exp))
        env['isureal.abuse'] = 'invalid_signature'
        raise APIError.new(403, 'image_forbidden')
      end

      # 削除状態は毎回確認する（即時反映も5秒以内の許容範囲に含まれる）。画像の中身は読まず、
      # パーティション分割された image_objects も引かない
      live = db.get_value(IMAGE_LIVE_SQL, input[:image_id], image.owner_user_id)
      raise APIError.new(403, 'image_forbidden') unless live
      raise APIError.new(403, 'image_forbidden') if exp <= Time.now.to_i

      blob(200, image.media_type, image.data)
    end
  end
end
