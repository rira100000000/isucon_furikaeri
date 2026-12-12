# frozen_string_literal: true

require 'mkmf'

# 署名（HMAC-SHA256 を 1000 回重ねる）を C で計算する拡張。OpenSSL の SHA256 を使う
abort 'openssl/sha.h が見つかりません（libssl-dev が必要）' unless have_header('openssl/sha.h')
abort 'libcrypto が見つかりません' unless have_library('crypto', 'SHA256_Init')
$CFLAGS << ' -O3 -Wno-deprecated-declarations'
create_makefile('isureal_sig')
