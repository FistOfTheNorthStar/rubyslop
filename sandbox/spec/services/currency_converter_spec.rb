require "rails_helper"

RSpec.describe CurrencyConverter do
  subject(:converter) { described_class.new(base_url: "https://rates.test/api") }

  let(:url) { "https://rates.test/api/latest?base=USD&symbols=EUR" }

  it "returns cents unchanged for EUR without calling the API" do
    expect(converter.to_eur_cents(500, "EUR")).to eq 500
  end

  it "converts using the API rate" do
    stub_request(:get, url).to_return(body: { rates: { EUR: 0.9 } }.to_json)
    expect(converter.to_eur_cents(1000, "usd")).to eq 900
  end

  it "converts an expense" do
    stub_request(:get, url).to_return(body: { rates: { EUR: 0.5 } }.to_json)
    expect(converter.convert_expense(build(:expense, amount_cents: 101, currency: "USD"))).to eq 51
  end

  it "raises Error on HTTP failure" do
    stub_request(:get, url).to_return(status: 503)
    expect { converter.to_eur_cents(1, "USD") }.to raise_error(described_class::Error, /503/)
  end

  it "raises Error on timeout" do
    stub_request(:get, url).to_timeout
    expect { converter.to_eur_cents(1, "USD") }.to raise_error(described_class::Error, /unavailable/)
  end

  it "raises Error when connection refused" do
    stub_request(:get, url).to_raise(Errno::ECONNREFUSED)
    expect { converter.to_eur_cents(1, "USD") }.to raise_error(described_class::Error)
  end

  it "raises Error on invalid JSON or missing rate" do
    stub_request(:get, url).to_return(body: "<html>")
    expect { converter.to_eur_cents(1, "USD") }.to raise_error(described_class::Error, /JSON/)
    stub_request(:get, url).to_return(body: { rates: {} }.to_json)
    expect { converter.to_eur_cents(1, "USD") }.to raise_error(described_class::Error, /no EUR rate/)
  end

  it "raises Error when base URL is not configured" do
    expect { described_class.new(base_url: nil).to_eur_cents(1, "USD") }
      .to raise_error(described_class::Error, /not configured/)
  end
end
