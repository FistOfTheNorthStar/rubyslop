module Api
  module V1
    class ExpensesController < BaseController
      before_action :require_admin!, only: %i[approve reject]
      before_action :set_expense, only: %i[show update destroy approve reject]
      before_action :require_owner_or_admin!, only: %i[update destroy]

      def index
        scope = team_expenses.order(:id)
        scope = scope.where(member_id: current_member.id) unless current_member.admin?
        scope = scope.where(status: params[:status]) if Expense.statuses.key?(params[:status])
        render json: scope.map { |e| serialize(e) }
      end

      def show
        render json: serialize(@expense)
      end

      def create
        expense = current_member.expenses.new(expense_params)
        if expense.save
          render json: serialize(expense), status: :created
        else
          render_invalid(expense)
        end
      end

      def update
        return render_error(:conflict, "Only pending expenses can be edited") unless @expense.pending?

        if @expense.update(expense_params)
          render json: serialize(@expense)
        else
          render_invalid(@expense)
        end
      end

      def destroy
        @expense.destroy!
        head :no_content
      end

      def approve = transition("approved")
      def reject = transition("rejected")

      private

      def team_expenses
        Expense.joins(:member).where(members: { team_id: current_member.team_id })
      end

      # Scoped to the current team; other teams' records look nonexistent.
      # Non-admins only see their own.
      def set_expense
        @expense = team_expenses.find(params[:id])
        raise ActiveRecord::RecordNotFound unless current_member.admin? || @expense.member_id == current_member.id
      end

      def require_owner_or_admin!
        ok = current_member.admin? || @expense.member_id == current_member.id
        render_error(:forbidden, "Not allowed") unless ok
      end

      def transition(status)
        return render_error(:conflict, "Expense is already #{@expense.status}") unless @expense.pending?

        @expense.update!(status: status)
        render json: serialize(@expense)
      end

      def expense_params
        params.require(:expense).permit(:amount_cents, :currency, :description, :receipt_url)
      end

      def serialize(e)
        e.as_json(only: %i[id member_id amount_cents currency description status receipt_url created_at updated_at])
      end
    end
  end
end
