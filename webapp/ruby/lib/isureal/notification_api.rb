# frozen_string_literal: true

require 'io/wait'

module Isureal
  class App
    # 受信者の状態（退会・地域変更）を確かめ直す間隔。新しい投稿期間は NotificationHub ですぐ起きるので、
    # この間隔は通知の遅れに関係しない（以前は 0.5 秒で、通知の確認が DB への問い合わせの最多だった）
    NOTIFICATION_POLL_INTERVAL = 5

    def get_notifications_handler
      session = current_session
      user_id = session.user_id
      connected_at = db.get_value!('SELECT clock_timestamp()')
      status 200
      headers['content-type'] = 'text/event-stream'
      body(lambda do |stream|
        Thread.new do
          stream_notification(stream, session, user_id, connected_at)
        ensure
          begin
            stream.close
          rescue IOError, SystemCallError
            nil
          end
        end
      end)
    end

    # 受信者の状態（退会・地域変更の検知用）と未配信の通知を1回の往復で取る（以前は2往復）
    NOTIFICATION_CHECK = <<~SQL
      SELECT u.region AS user_region, n.id, n.posting_window_id, n.region, n.created_at
      FROM users u
      LEFT JOIN LATERAL (
        SELECT n.id, n.posting_window_id, w.region, n.created_at
        FROM notifications n JOIN posting_windows w ON w.id = n.posting_window_id
        WHERE n.user_id = u.id AND n.created_at > $2 AND w.ended_at IS NULL
        ORDER BY n.created_at, n.id LIMIT 1
      ) n ON true
      WHERE u.id = $1 AND u.status = 'active'
    SQL

    def stream_notification(stream, session, user_id, connected_at)
      next_tick = monotonic_now + NOTIFICATION_POLL_INTERVAL
      loop do
        # DB を見る前に世代を覚えておく。見たあとに投稿期間ができても、wait がすぐ戻るので取りこぼさない
        seen = notification_hub.version
        begin
          row = db.get(NOTIFICATION_CHECK, user_id, connected_at)
        rescue StandardError => e
          Log.error('failed to get notification', e.message)
          return
        end
        return if row.nil? || row[:user_region] != session.region

        unless row[:id].nil?
          data = Response.encode_json({
            id: row[:id], postingWindowId: row[:posting_window_id],
            region: row[:region], createdAt: Response.format_time(row[:created_at]),
          }).chomp
          stream.write("data: #{data}\n\n")
          return
        end

        # 新しい投稿期間ができたらすぐ起きる。それがなくても NOTIFICATION_POLL_INTERVAL ごとに受信者の状態を確かめ直す
        now = monotonic_now
        if now < next_tick
          notification_hub.wait(seen, next_tick - now)
          return if stream.wait_readable(0)

          next_tick += NOTIFICATION_POLL_INTERVAL if monotonic_now >= next_tick
        else
          next_tick += NOTIFICATION_POLL_INTERVAL while next_tick <= now
        end
      end
    rescue IOError, SystemCallError
      nil
    end

    def monotonic_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
