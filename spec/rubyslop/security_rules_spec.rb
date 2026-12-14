# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Security/HardcodedSecret" do
  let(:fake_gitlab) { "gldt-#{'a1B2' * 5}" }

  it "flags credentials in URLs, token query parameters and well-known token formats" do
    found = offenses("Security/HardcodedSecret", <<~RUBY, path: "Gemfile")
      source "https://gitlab+deploy-token-7:#{fake_gitlab}@gitlab.example.org/team/shared.git"
      gem "shared", git: "https://ci:s3cr3tPassw0rd@git.internal.io/shared.git"
      URL = "https://api.vendor.io/v1/items?api_key=9f8e7d6c5b4a3210"
      TOKEN = "#{fake_gitlab}"
    RUBY
    expect(lines_of(found)).to eq [1, 2, 3, 4]
    expect(found.map(&:message).join).not_to include(fake_gitlab, "s3cr3tPassw0rd")
    expect(found.first.message).to include("bundle config")
  end

  it "flags a password in a URL without a user name" do
    found = offenses("Security/HardcodedSecret", <<~RUBY, path: "config/initializers/redis.rb")
      REDIS_URL = "redis://:Sup3rS3cretPassw0rd@cache.internal.net:6379/0"
      LOCAL = "redis://:devpassword@localhost:6379/0"
      BARE = "redis://@cache.internal.net:6379/0"
    RUBY
    expect(found.map { |offense| [offense.line, offense.message[/\A.*? is written/]] })
      .to eq [[1, "Credential in URL for cache.internal.net is written"]]
  end

  it "accepts interpolated, placeholder, local and test credentials" do
    found = offenses("Security/HardcodedSecret", <<~'RUBY', path: "config/initializers/clients.rb")
      url = "https://#{ENV.fetch('USER')}:#{ENV.fetch('TOKEN')}@gitlab.com/x.git"
      dev = "postgres://postgres:postgres@localhost/app_dev"
      doc = "https://user:password@host.example/path"
      tpl = "https://api.vendor.io/items?api_key=%{key}"
      plain = "git@github.com:org/repo.git"
      dsn = "https://0123456789abcdef0123456789abcdef@o451.ingest.de.sentry.io/4509"
    RUBY
    expect(found).to be_empty
    in_spec = offenses("Security/HardcodedSecret", %(x = "https://u:realpass123@vendor.io"\n), path: "spec/x_spec.rb")
    expect(in_spec).to be_empty
  end
end
