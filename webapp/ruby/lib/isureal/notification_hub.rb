# frozen_string_literal: true

module Isureal
  # 新しい投稿期間（＝通知）ができたことを、プロセス内の SSE 接続に知らせる。
  # 通知は投稿期間を開くトランザクションで投稿期間と一緒に作られるので、
  # 最新の投稿期間が変わったことを1本のスレッドで監視すれば、各接続はそのときだけ DB を見ればよい。
  # （以前は接続ごとに 0.5 秒間隔で DB を見ていたため、通知が平均 0.25 秒遅れていた）
  class NotificationHub
    POLL_INTERVAL = 0.05
    ERROR_BACKOFF = 0.5

    def initialize(db)
      @db = db
      @mutex = Mutex.new
      @cond = ConditionVariable.new
      @version = 0
      @pid = nil
    end

    # 現在の世代。投稿期間が新しくできるたびに増える
    def version
      ensure_started
      @version
    end

    # 世代が seen から変わるか、timeout 秒たつまで待つ
    def wait(seen, timeout)
      ensure_started
      @mutex.synchronize do
        @cond.wait(@mutex, timeout) if @version == seen
      end
    end

    private

    # Puma のワーカーごと（fork 後のプロセスごと）に監視スレッドを1本だけ起こす
    def ensure_started
      return if @pid == Process.pid

      @mutex.synchronize do
        return if @pid == Process.pid

        @pid = Process.pid
        Thread.new { watch }
      end
    end

    def watch
      last = nil
      loop do
        begin
          latest = @db.get_value('SELECT max(created_at) FROM posting_windows')
          if latest != last
            last = latest
            @mutex.synchronize do
              @version += 1
              @cond.broadcast
            end
          end
        rescue StandardError => e
          Log.error('failed to watch posting windows', e.message)
          sleep ERROR_BACKOFF
        end
        sleep POLL_INTERVAL
      end
    end
  end
end
