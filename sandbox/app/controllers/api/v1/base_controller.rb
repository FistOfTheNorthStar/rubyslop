module Api
  module V1
    class BaseController < ActionController::API
      before_action :authenticate!

      rescue_from ActiveRecord::RecordNotFound do
        render_error(:not_found, "Not found")
      end
      rescue_from ActionController::ParameterMissing do |e|
        render_error(:bad_request, e.message)
      end

      attr_reader :current_member

      private

      def authenticate!
        token = request.authorization.to_s[/\ABearer (\S+)\z/, 1]
        @current_member = token && Member.find_by(api_token: token)
        render_error(:unauthorized, "Invalid or missing API token") unless @current_member
      end

      def require_admin!
        render_error(:forbidden, "Admin access required") unless current_member.admin?
      end

      def render_error(status, message, details = nil)
        body = { error: message }
        body[:details] = details if details
        render json: body, status: status
      end

      def render_invalid(record)
        render_error(:unprocessable_content, "Validation failed", record.errors.to_hash)
      end
    end
  end
end
