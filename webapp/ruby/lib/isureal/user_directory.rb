# frozen_string_literal: true

module Isureal
  # ユーザー検索用の一覧（ID・ユーザー名・表示名・有効か）をプロセス内に持つ。
  # 以前は検索のたびに全ユーザー（約 1100 人）を DB で並べ替えて読んでいた（1 回 40ms 前後）。
  #
  # users の username・display_name・status が変わるとトリガーが search_seq を振り直すので、
  # 検索のたびに「前回より後の番号の行」だけを読んで一覧を最新にする（変わっていなければ数行も読まない）。
  # 行が消えたとき（初期化）は件数が合わなくなるので、全部読み直す。
  #
  # 並び順: DB の照合順序（en_US.utf8）は、ユーザー名に使える文字（[a-z0-9_.-]）ではバイト順と一致する
  # （実データと無作為の文字列で確認済み）ので、Ruby の文字列比較で ORDER BY username, id と同じ順になる。
  class UserDirectory
    Entry = Struct.new(:id, :username, :display_name, :active)

    # 番号を取ってからコミットするまでの間に、後の番号が先にコミットされることがあるので、少し前から読み直す
    RECENT_MARGIN = 20

    SYNC_SQL = <<~SQL
      SELECT c.total, u.id, u.username, u.display_name, u.status, u.search_seq
      FROM (SELECT count(*) AS total FROM users) c
      LEFT JOIN users u ON u.search_seq > $1
    SQL

    FULL_SQL = 'SELECT id, username, display_name, status, coalesce(search_seq, 0) AS search_seq FROM users'

    def initialize
      @mutex = Mutex.new
      @entries = {}
      @sorted = nil
      @last_seq = nil
    end

    # 最新に合わせた一覧を (username, id) の順で返す
    def sorted(db)
      @mutex.synchronize do
        sync(db)
        @sorted ||= @entries.values.sort_by { |entry| [entry.username, entry.id] }.freeze
      end
    end

    private

    def sync(db)
      if @last_seq
        rows = db.select(SYNC_SQL, [@last_seq - RECENT_MARGIN, 0].max)
        rows.each { |row| apply(row) unless row[:id].nil? }
        return if rows.first[:total] == @entries.size
      end
      @entries = {}
      @sorted = nil
      @last_seq = 0
      db.select(FULL_SQL).each { |row| apply(row) }
    end

    def apply(row)
      seq = Integer(row[:search_seq])
      @last_seq = seq if seq > @last_seq
      entry = Entry.new(row[:id], row[:username], row[:display_name], row[:status] == 'active').freeze
      return if @entries[entry.id] == entry

      @entries[entry.id] = entry
      @sorted = nil
    end
  end
end
