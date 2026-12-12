#!/bin/sh
# Ruby 実装を Puma でフォアグラウンド起動する（app-entrypoint.sh から isureal として呼ばれる）
cd /app/ruby
# Ruby のスレッド切り替え間隔を 100ms（既定）→ 10ms に。CPU を使うスレッドが GVL を長く握らず、
# DB から戻ったスレッド（投稿期間を開く処理など）がすぐ再開できる。Puma のワーカーは fork なので起動時の値を引き継ぐ
export RUBY_THREAD_TIMESLICE="${RUBY_THREAD_TIMESLICE:-10}"
exec bundle exec puma -C config/puma.rb
