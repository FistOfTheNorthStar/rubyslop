module Api
  module V1
    class TeamExportsController < BaseController
      before_action :require_admin!

      HEADERS = %w[id member_email amount_cents currency description receipt_url created_at].freeze

      def show
        expenses = Expense.approved.joins(:member).includes(:member)
                          .where(members: { team_id: current_member.team_id }).order(:id)
        lines = [ HEADERS ] + expenses.map do |e|
          [ e.id, e.member.email, e.amount_cents, e.currency, e.description, e.receipt_url, e.created_at.iso8601 ]
        end
        send_data lines.map { |row| row.map { |v| cell(v) }.join(",") }.join("\r\n") + "\r\n",
                  type: "text/csv", filename: "approved_expenses.csv"
      end

      private

      # RFC 4180 quoting, plus neutralise spreadsheet formula injection.
      def cell(value)
        s = value.to_s
        s = "'#{s}" if s.match?(/\A[=+\-@\t\r]/) && !value.is_a?(Integer)
        s.match?(/[",\r\n]/) ? "\"#{s.gsub('"', '""')}\"" : s
      end
    end
  end
end
