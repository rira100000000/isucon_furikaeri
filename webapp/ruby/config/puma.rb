# frozen_string_literal: true

RubyVM::YJIT.enable if defined?(RubyVM::YJIT.enable)

port Integer(ENV.fetch('ISUREAL_PORT', '8080'))
environment 'production'
workers Integer(ENV.fetch('ISUREAL_WORKERS', '2'))
threads_count = Integer(ENV.fetch('ISUREAL_THREADS', '16'))
threads threads_count, threads_count

# CPU プロファイル（ISUREAL_STACKPROF=1 のときだけ）。ワーカーごとに起動時から計測し、
# ワーカーの終了時（コンテナの再起動など）に ISUREAL_STACKPROF_DIR へ書き出す
if ENV['ISUREAL_STACKPROF'] == '1'
  require 'fileutils'
  require 'stackprof'
  stackprof_dir = ENV.fetch('ISUREAL_STACKPROF_DIR', '/tmp/stackprof')
  stackprof_mode = ENV.fetch('ISUREAL_STACKPROF_MODE', 'cpu').to_sym

  before_worker_boot do
    StackProf.start(mode: stackprof_mode, interval: 1000, raw: true)
  end

  before_worker_shutdown do
    StackProf.stop
    FileUtils.mkdir_p(stackprof_dir)
    StackProf.results(File.join(stackprof_dir, "#{stackprof_mode}-#{Process.pid}.dump"))
  end
end
