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
    expect([code, out.strip]).to eq [0, "0 offenses in 0 of 2 files"]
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

  it "checks only the given paths, relative to the root" do
    write("app/jobs/job.rb", "x = y rescue nil\n")
    _, out, = run_cli("-r", @root, "app/jobs")
    expect(out.lines.grep(/SwallowedException/).map { |line| line[/\A[^:]+:\d+/] }).to eq ["app/jobs/job.rb:1"]
  end

  it "refuses a path that matches no checked file instead of passing on nothing" do
    expect(run_cli("-r", @root, "app/modles")).to eq [2, "", "rubyslop: no files to check under app/modles " \
                                                             "(paths are relative to the root #{@root}; " \
                                                             "excluded paths are not checked)\n"]
    expect(run_cli("-r", @root, "vendor").first).to eq 2
  end

  it "refuses a path outside the root" do
    code, _, err = run_cli("-r", File.join(@root, "app"), "../vendor")
    expect([code, err]).to eq [2, "rubyslop: ../vendor is outside the root #{File.join(@root, "app")}\n"]
  end

  it "treats the root itself as a path to mean everything" do
    expect(run_cli("-r", @root, @root)[1]).to include("app/models/thing.rb:2:")
  end

  it "emits JSON" do
    _, out, = run_cli("-f", "json", @root)
    expect(JSON.parse(out).fetch("summary")).to eq("Errors/SwallowedException" => 1)
  end

  it "reports unknown formats as usage errors" do
    code, _, err = run_cli("-f", "xml", @root)
    expect([code, err]).to eq [2, "rubyslop: unknown format \"xml\" (text, summary, json, sarif, codeclimate)\n"]
  end

  it "emits SARIF with rule metadata and locations" do
    _, out, = run_cli("-f", "sarif", @root)
    run = JSON.parse(out).fetch("runs").first
    result = run.fetch("results").first
    rule = run.dig("tool", "driver", "rules", result.fetch("ruleIndex"))
    expect([result["ruleId"], rule["id"], result["level"]]).to eq ["Errors/SwallowedException"] * 2 + ["error"]
    expect(result.dig("locations", 0, "physicalLocation", "region", "startLine")).to eq 2
  end

  it "emits GitLab code quality issues whose fingerprints survive line shifts" do
    issue = JSON.parse(run_cli("-f", "codeclimate", @root)[1]).first
    write("app/models/thing.rb", "\n\nclass Thing\n  def load = JSON.parse(raw) rescue nil\nend\n")
    shifted = JSON.parse(run_cli("-f", "codeclimate", @root)[1]).first
    expect(issue).to include("check_name" => "Errors/SwallowedException", "severity" => "major")
    expect([shifted.dig("location", "lines", "begin"), shifted["fingerprint"]]).to eq [4, issue["fingerprint"]]
  end

  describe "--changed" do
    def git(*args) = system("git", "-C", @root, *args, out: File::NULL, err: File::NULL, exception: true)

    before do
      write("app/models/old.rb", "class Old\n  def a = x rescue nil\n  def b = 1\nend\n")
      git("init", "-q", "-b", "main")
      git("add", "-A")
      git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "base")
      git("checkout", "-q", "-b", "feature")
    end

    it "reports only offenses on lines changed since the merge base, plus new files" do
      write("app/models/old.rb", "class Old\n  def a = x rescue nil\n  def b = y rescue nil\nend\n")
      write("app/models/fresh.rb", "z = w rescue nil\n")
      _, out, = run_cli("-r", @root, "--changed", "main")
      expect(out.lines.grep(/SwallowedException/).map { |line| line[/\A[^:]+:\d+/] })
        .to eq ["app/models/fresh.rb:1", "app/models/old.rb:3"]
      expect(run_cli("-r", @root, "--changed", "main", "--all-lines")[1]).to include("app/models/old.rb:2")
    end

    %w[diff.noprefix diff.mnemonicPrefix].each do |setting|
      it "finds the changed files when #{setting} is set" do
        git("config", setting, "true")
        write("app/models/old.rb", "class Old\n  def a = x rescue nil\n  def b = y rescue nil\nend\n")
        code, out, = run_cli("-r", @root, "--changed", "main")
        expect([code, out]).to match [1, a_string_including("app/models/old.rb:3")]
      end
    end

    it "reports an offense whose construct was changed below its first line" do
      write("spec/models/old_spec.rb", "RSpec.describe Old do\n  it 'adds' do\n    expect(Old.new.b).to eq(1)\n  end\nend\n")
      git("add", "-A")
      git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "spec")
      write("spec/models/old_spec.rb", "RSpec.describe Old do\n  it 'adds' do\n    Old.new.b\n  end\nend\n")
      code, out, = run_cli("-r", @root, "--changed", "HEAD", "--only", "Spec/CannotFail")
      expect([code, out]).to match [1, a_string_including("spec/models/old_spec.rb:2")]
    end

    it "passes when the changed files are all excluded" do
      write("vendor/bundle/gem.rb", "x = y rescue nil\nz = 1\n")
      expect(run_cli("-r", @root, "--changed", "main").first).to eq 0
    end
  end
end
