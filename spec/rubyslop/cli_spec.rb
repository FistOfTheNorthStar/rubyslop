# frozen_string_literal: true

require "spec_helper"
require "stringio"

RSpec.describe Rubyslop::CLI do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = dir
      example.run
    end
  end

  def write(path, content)
    full = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  def run_cli(*argv)
    out = StringIO.new
    err = StringIO.new
    code = described_class.new(out:, err:).run(argv)
    [code, out.string, err.string]
  end

  before do
    write("Gemfile", "")
    write("app/models/thing.rb", "class Thing\n  def load = JSON.parse(raw) rescue nil\nend\n")
    write("vendor/bundle/gem.rb", "x = y rescue nil\n")
  end

  it "reports offenses with file:line and fails on errors" do
    code, out, = run_cli(@root)
    expect(code).to eq 1
    expect(out).to include("app/models/thing.rb:2:")
    expect(out).to include("Errors/SwallowedException")
    expect(out).not_to include("vendor/")
  end

  it "respects inline disables" do
    write("app/models/thing.rb", "data = JSON.parse(raw) rescue nil # rubyslop:disable Errors/SwallowedException\n")
    code, out, = run_cli(@root)
    expect([code, out.strip]).to eq [0, "0 offenses in 0 of 1 files"]
  end

  it "reads .rubyslop.yml to disable rules and raise the fail level" do
    write(".rubyslop.yml", { "fail_level" => "info", "rules" => { "Errors/SwallowedException" => { "enabled" => false } } }.to_yaml)
    write("app/models/user.rb", "class User\n  def admin? = role == 'admin'\n  def check = admin? == true\nend\n")
    code, out, = run_cli(@root)
    expect(code).to eq 1
    expect(out).to include("Ruby/BooleanComparison")
    expect(out).not_to include("SwallowedException")
  end

  it "deletes unmarked comments in place with --fix and passes afterwards" do
    write("app/models/thing.rb", "# frozen_string_literal: true\n\n# A thing\nclass Thing; end # the end\n")
    code, out, = run_cli("--fix", "--only", "Comments/Unmarked", @root)
    expect(code).to eq 0
    expect(out).to include("[fixed] Comments/Unmarked", "2 fixed")
    expect(File.read(File.join(@root, "app/models/thing.rb"))).to eq "# frozen_string_literal: true\n\nclass Thing; end\n"
    expect(run_cli("--only", "Comments/Unmarked", @root).first).to eq 0
  end

  it "emits JSON" do
    _, out, = run_cli("-f", "json", @root)
    expect(JSON.parse(out).fetch("summary")).to eq("Errors/SwallowedException" => 1)
  end

  it "reports unknown formats as usage errors" do
    code, _, err = run_cli("-f", "xml", @root)
    expect([code, err]).to eq [2, "rubyslop: unknown format \"xml\" (text, summary, json)\n"]
  end
end
