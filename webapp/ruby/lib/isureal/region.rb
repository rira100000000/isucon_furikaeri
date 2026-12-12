# frozen_string_literal: true

module Isureal
  class App
    # 別リージョンのサーバ（asia の nginx）から転送されてきたことを示す合言葉。空なら転送を受けない
    OFFLOAD_SECRET = ENV.fetch('ISUREAL_OFFLOAD_SECRET', '')

    def region_middleware
      session = current_session
      raise APIError.new(401, 'invalid_session') if session.nil?
      raise APIError.new(403, 'region_mismatch') if session.region != config.region && !offloaded_request?

      yield
    end

    def offloaded_request?
      return false if OFFLOAD_SECRET.empty?

      Rack::Utils.secure_compare(request.get_header('HTTP_X_ISUREAL_OFFLOAD').to_s, OFFLOAD_SECRET)
    end
  end
end
