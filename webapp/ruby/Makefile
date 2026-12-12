.PHONY: install ext run test

install: ext
	bundle config set --local deployment true
	bundle config set --local without test
	bundle install

# 署名計算の C 拡張をビルドして lib/ に置く（libssl-dev が必要）
ext:
	cd ext/isureal_sig && ruby extconf.rb && $(MAKE) && cp isureal_sig.so ../../lib/isureal_sig.so

run:
	bundle exec puma -C config/puma.rb

test:
	bundle config unset --local without
	bundle install
	bundle exec ruby -Itest -e 'Dir["test/*_test.rb"].each { |file| require File.expand_path(file) }'
