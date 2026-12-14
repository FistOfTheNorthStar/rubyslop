# frozen_string_literal: true

require "spec_helper"

RSpec.describe Rubyslop::Project do
  def write(root, path, content)
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  def project(root) = described_class.new(root:, config: Rubyslop::Config.new, index: Rubyslop::Index.new)

  describe "#text_word?" do
    it "finds words in the project's config, templates and env files" do
      Dir.mktmpdir do |root|
        write(root, "config/settings.yml", "payout_threshold: 5\n")
        write(root, "app/views/home/index.html.erb", "<%= greeting_line %>\n")
        write(root, ".env.example", "SMTP_USER_NAME=\n")

        expect(%w[payout_threshold greeting_line SMTP_USER_NAME].map { |word| project(root).text_word?(word) })
          .to eq [true, true, true]
      end
    end

    it "skips worktrees, nested checkouts, node_modules and excluded directories" do
      Dir.mktmpdir do |root|
        write(root, ".claude/worktrees/old/.git", "gitdir: ../../../.git/worktrees/old\n")
        write(root, ".claude/worktrees/old/config/settings.yml", "worktree_word: 1\n")
        write(root, "engines/vendored/.git/HEAD", "ref: refs/heads/main\n")
        write(root, "engines/vendored/config.yml", "nested_checkout_word: 1\n")
        write(root, "frontend/node_modules/pkg/index.js", "dependency_word = 1\n")
        write(root, "public/packs/manifest.json", %({"excluded_word": 1}\n))

        words = %w[worktree_word nested_checkout_word dependency_word excluded_word]
        expect(words.select { |word| project(root).text_word?(word) }).to be_empty
      end
    end
  end
end
