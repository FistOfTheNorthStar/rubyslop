# Builds a per-team summary of approved spend (in EUR) over the past week.
class WeeklySummaryJob < ApplicationJob
  queue_as :default

  def perform(now: Time.current, converter: CurrencyConverter.new)
    range = (now - 1.week)..now
    summaries = Team.find_each.map { |team| summarize(team, range, converter) }
    summaries.each { |s| Rails.logger.info("[WeeklySummary] #{s.to_json}") }
    summaries
  end

  private

  def summarize(team, range, converter)
    totals = team.expenses.approved.where(created_at: range).group(:currency).sum(:amount_cents)
    total = 0
    failed = []
    totals.each do |currency, cents|
      total += converter.to_eur_cents(cents, currency)
    rescue CurrencyConverter::Error => e
      Rails.logger.warn("[WeeklySummary] team=#{team.id} #{currency}: #{e.message}")
      failed << currency
    end
    { team_id: team.id, team_name: team.name, period: [range.begin, range.end],
      approved_total_eur_cents: total, unconverted_currencies: failed }
  end
end
