module Api
  module V1
    class HealthController < ActionController::API
      def show
        ActiveRecord::Base.connection.execute("SELECT 1")
        render json: {
          status: "ok",
          app: "faultline",
          database: "ok",
          timestamp: Time.current.utc.iso8601
        }
      rescue StandardError => e
        render json: {
          status: "degraded",
          app: "faultline",
          database: "error",
          error: e.class.name,
          timestamp: Time.current.utc.iso8601
        }, status: :service_unavailable
      end
    end
  end
end
