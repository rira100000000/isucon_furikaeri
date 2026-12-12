# frozen_string_literal: true

require 'securerandom'

module Isureal
  class App
    OPEN_POSTING_WINDOW_REQUEST = {
      region: { json: 'region' },
      local_date: { json: 'localDate' },
      on_time_seconds: { json: 'onTimeSeconds', type: :int },
    }.freeze

    # $1=region, $2=local_date, $3=新しい期間の id, $4=on_time_seconds
    # - conflict: 同じ日以降の期間がすでにあれば何もしない（行を返さない → 409）
    # - ended: いま有効な期間を閉じる。new_window がこれを集計してから INSERT するので、
    #   「有効な期間は1つ」のユニークインデックスに先に古い期間が閉じた状態で当たる
    # - notified: そのリージョンの有効なユーザー全員に通知を作る（宛先は文の開始時点で確定したユーザー）
    OPEN_POSTING_WINDOW = <<~SQL
      WITH conflict AS (
        SELECT EXISTS(SELECT 1 FROM posting_windows WHERE region = $1 AND local_date >= $2) AS found
      ), now AS (
        SELECT clock_timestamp() AS t
      ), ended AS (
        UPDATE posting_windows SET ended_at = (SELECT t FROM now)
        WHERE region = $1 AND ended_at IS NULL AND NOT (SELECT found FROM conflict)
        RETURNING id
      ), new_window AS (
        INSERT INTO posting_windows (id, region, local_date, starts_at, on_time_deadline)
        SELECT $3, $1, $2, now.t, now.t + make_interval(secs => $4)
        FROM now CROSS JOIN (SELECT count(*) FROM ended) closed
        WHERE NOT (SELECT found FROM conflict)
        RETURNING id, region, local_date, starts_at, on_time_deadline, ended_at
      ), notified AS (
        INSERT INTO notifications (id, user_id, posting_window_id, created_at)
        SELECT gen_random_uuid()::text, u.id, w.id, w.starts_at
        FROM new_window w JOIN users u ON u.region = w.region AND u.status = 'active'
      )
      SELECT id, region, local_date, starts_at, on_time_deadline, ended_at FROM new_window
    SQL

    def open_posting_window_handler
      input = bind(OPEN_POSTING_WINDOW_REQUEST)
      region = input[:region]
      local_date = parse_date(input[:local_date])
      raise APIError.new(400, 'invalid_posting_window') if !valid_region?(region) || local_date.nil?

      seconds = input[:on_time_seconds] || (24 * 60 * 60)
      # 1文で開く（以前はトランザクション内で8往復）。asia アプリは GVL の取り合いで、DB から戻るたびに
      # 待たされるので、往復回数がそのまま応答時間（＝全員のゲート通過時間）に効く。
      # 同じリージョンを同時に開いた場合は、(region, local_date) と「リージョンに有効な期間は1つ」の
      # ユニークインデックスで片方が失敗するので、それを 409 にする（以前の直列化と同じ結果）
      row = begin
        db.get(OPEN_POSTING_WINDOW, region, local_date, SecureRandom.uuid, seconds)
      rescue PG::UniqueViolation
        raise APIError.new(409, 'posting_window_conflict')
      end
      raise APIError.new(409, 'posting_window_conflict') if row.nil?

      window = PostingWindow.new(**row)
      json_response(201, {
        id: window.id, region: window.region, localDate: window.local_date.iso8601,
        startsAt: Response.format_time(window.starts_at), onTimeDeadline: Response.format_time(window.on_time_deadline),
      })
    end
  end
end
