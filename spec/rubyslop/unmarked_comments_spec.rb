# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Comments/Unmarked" do
  def fixed_source(source, **options)
    found = offenses("Comments/Unmarked", source, **options)
    Rubyslop::Corrector.apply(source, found.map(&:correction)).first
  end

  it "deletes narration, history, TODOs and commented-out code, keeping marked and machine comments" do
    source = <<~RUBY
      #!/usr/bin/env ruby
      # frozen_string_literal: true

      # Handles user stuff
      class UserService
        # IMPORTANT: Menuez-app returns 404 for archived users,
        # so a missing user is not an error here.
        def find(id)
          # Find the user
          # old: User.where(id: id).first
          User.find_by(id: id) # look it up
        end

        # TODO: add caching

        def admin?(user) = user.role == "admin" # rubocop:disable Style/Foo
        # rubocop:disable Metrics/AbcSize
        #: (User) -> bool
        def big?(user) = user.size > 3 # :nocov:
      end
    RUBY

    expect(fixed_source(source)).to eq <<~RUBY
      #!/usr/bin/env ruby
      # frozen_string_literal: true

      class UserService
        # IMPORTANT: Menuez-app returns 404 for archived users,
        # so a missing user is not an error here.
        def find(id)
          User.find_by(id: id)
        end

        def admin?(user) = user.role == "admin" # rubocop:disable Style/Foo
        # rubocop:disable Metrics/AbcSize
        #: (User) -> bool
        def big?(user) = user.size > 3 # :nocov:
      end
    RUBY
  end

  it "reports one offense per removable run, with its extent" do
    found = offenses("Comments/Unmarked", "# one\n# two\nx = 1 # three\n")
    expect(found.map { |offense| [offense.line, offense.end_line, offense.message.split(" is ").first] })
      .to eq [[3, 3, "Trailing comment"], [1, 2, "2-line comment"]]
  end

  it "keeps a marked line and the rest of its block, dropping the labels above it" do
    source = "# Jobs\n# IMPORTANT: No jobs yet;\n# Sidekiq stays so one can be added.\ngem \"sidekiq\"\n"
    expect(fixed_source(source)).to eq "# IMPORTANT: No jobs yet;\n# Sidekiq stays so one can be added.\ngem \"sidekiq\"\n"
  end

  it "removes =begin/=end blocks" do
    expect(fixed_source("x = 1\n=begin\nold docs\n=end\ny = 2\n")).to eq "x = 1\ny = 2\n"
  end

  it "accepts custom markers, keep patterns and YARD docs when configured" do
    source = "# WHY: the API is eventually consistent\n# @param id [Integer]\n# @return [User]\ndef find(id) = id\n# billing:sync\nx = 1\n"
    options = { "markers" => ["WHY:"], "keep_patterns" => ['\A#\s*billing:'], "keep_yard" => true }
    expect(fixed_source(source, options:)).to eq source
  end

  it "replaces NarratingComment and AiVoice findings on the lines it removes" do
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "app"))
      File.write(File.join(root, "app/a.rb"), "def a\n  # Find the user by id\n  user = User.find(id)\nend\n")
      result = Rubyslop::Runner.new(root:, only: ["Comments"]).run
      expect(result.offenses.map(&:rule_id)).to eq ["Comments/Unmarked"]
    end
  end
end
