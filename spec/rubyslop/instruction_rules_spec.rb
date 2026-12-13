# frozen_string_literal: true

require "spec_helper"

RSpec.describe "instruction file rules" do
  describe "Instructions/Shouting" do
    it "flags emphasis words, runs of capitals and repeated exclamation marks" do
      found = offenses("Instructions/Shouting", <<~MARKDOWN, path: "CLAUDE.md")
        # Project
        IMPORTANT: run the linter.
        You MUST NOT edit migrations.
        Run the tests before committing.
        THIS RULE HAS NO EXCEPTIONS.
        Use tabs!!
      MARKDOWN
      expect(lines_of(found)).to eq [2, 3, 5, 6]
    end

    it "leaves code, acronyms and plain rules alone" do
      found = offenses("Instructions/Shouting", <<~MARKDOWN, path: ".claude/rules/api.md")
        Never edit migrations: they have already run in production.
        The API returns JSON over HTTPS. Set `ALWAYS_ON=1`.
        Locales: EN, NL, FR, DE, FI, SV.
        ```sh
        export NEVER=1 MUST=2
        ```
      MARKDOWN
      expect(found).to eq []
    end
  end

  describe "Instructions/StallPrompt" do
    it "flags lines that push the agent to keep working" do
      found = offenses("Instructions/StallPrompt", <<~MARKDOWN, path: "AGENTS.md")
        Keep going until everything works.
        Don't be lazy.
        Loop until done.
      MARKDOWN
      expect(lines_of(found)).to eq [1, 2, 3]
    end

    it "leaves a rule that names its check alone" do
      found = offenses("Instructions/StallPrompt", "Done means `bundle exec rspec` exits 0.\n", path: "AGENTS.md")
      expect(found).to eq []
    end
  end

  describe "Instructions/TooLong" do
    it "flags a CLAUDE.md past the limit" do
      found = offenses("Instructions/TooLong", "rule\n" * 201, path: "CLAUDE.md")
      expect(lines_of(found)).to eq [201]
    end

    it "leaves a short CLAUDE.md and a long skill alone" do
      short = offenses("Instructions/TooLong", "rule\n" * 200, path: "CLAUDE.md")
      skill = offenses("Instructions/TooLong", "step\n" * 400, path: ".claude/skills/deploy/SKILL.md")
      expect(short + skill).to eq []
    end
  end

  describe "Instructions/NoCheckCommand" do
    it "flags a root CLAUDE.md that names no command to check the work" do
      found = offenses("Instructions/NoCheckCommand", "# App\nWe use Rails. Write good tests.\n", path: "CLAUDE.md")
      expect(lines_of(found)).to eq [1]
    end

    it "leaves a CLAUDE.md with a test command, and nested files, alone" do
      root = offenses("Instructions/NoCheckCommand", "Run `bundle exec rspec`.\n", path: "CLAUDE.md")
      nested = offenses("Instructions/NoCheckCommand", "Models live here.\n", path: "app/models/CLAUDE.md")
      expect(root + nested).to eq []
    end
  end

  describe "running on a project" do
    it "checks instruction files with instruction rules only and honours disable comments" do
      Dir.mktmpdir do |root|
        File.write(File.join(root, "CLAUDE.md"), <<~MARKDOWN)
          Run `rake test`. The key is https://user:hunter2hunter2@example.com/x
          <!-- rubyslop:disable-next-line Instructions/Shouting -->
          IMPORTANT: one.
          IMPORTANT: two.
        MARKDOWN
        result = Rubyslop::Runner.new(root:).run
        expect(result.errors).to eq []
        expect(result.offenses.map { |found| [found.rule_id, found.line] }).to eq [["Instructions/Shouting", 4]]
      end
    end
  end
end
