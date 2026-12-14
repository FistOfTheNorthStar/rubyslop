# frozen_string_literal: true

require "spec_helper"

RSpec.describe Rubyslop::Config do
  def excluded(patterns, paths)
    config = described_class.new("exclude" => patterns)
    paths.select { |path| config.excluded?(path) }
  end

  it "excludes directories named by a glob, at any depth" do
    paths = %w[app/generated/x.rb generated/x.rb app/generated/deep/.x.rb app/a/b/fixtures/y.rb]
    expect(excluded(%w[**/generated/** app/**/fixtures/**], paths)).to eq paths
  end

  it "leaves files outside the excluded directories alone" do
    paths = %w[app/generated.rb app/regenerated/x.rb lib/a/fixtures/y.rb app/legacy_tools/z.rb]
    expect(excluded(%w[**/generated/** app/**/fixtures/** app/legacy/**], paths)).to eq []
  end

  it "excludes everything under a literal directory and files matching a glob" do
    paths = %w[app/legacy/a/.b.rb db/schema.rb db/queue_schema.rb]
    expect(excluded(%w[app/legacy/**], [*paths, "db/migrate/1_schema.rb"])).to eq paths
  end
end
