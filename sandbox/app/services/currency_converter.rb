require "net/http"
require "json"

# Converts amounts to EUR using an external exchange-rate API.
# Expects GET {EXCHANGE_RATE_API_URL}/latest?base=USD&symbols=EUR
# returning {"rates": {"EUR": 0.92}}.
class CurrencyConverter
  class Error < StandardError; end

  TARGET = "EUR".freeze
  TIMEOUT = 5

  def initialize(base_url: ENV["EXCHANGE_RATE_API_URL"])
    @base_url = base_url
  end

  # Returns integer EUR cents.
  def to_eur_cents(amount_cents, currency)
    currency = currency.to_s.upcase
    return amount_cents if currency == TARGET

    (amount_cents * rate(currency)).round
  end

  def convert_expense(expense)
    to_eur_cents(expense.amount_cents, expense.currency)
  end

  def rate(currency)
    raise Error, "EXCHANGE_RATE_API_URL is not configured" if @base_url.blank?

    uri = URI.parse("#{@base_url.chomp('/')}/latest")
    uri.query = URI.encode_www_form(base: currency, symbols: TARGET)
    response = get(uri)
    raise Error, "exchange rate API returned HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    value = JSON.parse(response.body).dig("rates", TARGET)
    raise Error, "no #{TARGET} rate for #{currency}" unless value.is_a?(Numeric) && value.positive?

    value
  rescue JSON::ParserError
    raise Error, "exchange rate API returned invalid JSON"
  rescue URI::InvalidURIError
    raise Error, "invalid exchange rate URL"
  rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError => e
    raise Error, "exchange rate API unavailable (#{e.class})"
  end

  private

  def get(uri)
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                    open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
      http.request(Net::HTTP::Get.new(uri))
    end
  end
end
