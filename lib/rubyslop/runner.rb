# frozen_string_literal: true

module Rubyslop
  Result = Data.define(:root, :files, :offenses, :errors) do
    def code_lines = files.sum(&:code_lines)
    def worst_severity = offenses.map(&:severity_rank).max
  end

  class Runner
    # why: The .claude paths are spelled out because a bare .claude/** would descend into .claude/worktrees.
    PATTERNS = ["**/*.rb", "**/*.rake", "**/*.gemspec", "**/Gemfile", "**/gems.rb",
                "**/{CLAUDE,CLAUDE.local,AGENTS}.md", ".claude/{CLAUDE,CLAUDE.local}.md",
                ".claude/{rules,skills,agents,commands}/**/*.md"].freeze

    def initialize(root:, targets: [], changed_paths: [], only: nil, config: nil)
      @root = File.expand_path(root)
      @required = targets.map { |target| relative(target) }.compact
      @targets = @required + changed_paths
      @only = only
      @config = config || Config.load(@root)
    end

    def run
      errors = []
      files = discover
      reject_unmatched_targets(files)
      index = Index.new
      files.each { |file| index_file(index, file, errors) }
      project = Project.new(root: @root, config: @config, index:)
      rules = active_rules(project)
      targeted = files.select { |file| targeted?(file) }
      offenses = targeted.flat_map { |file| check_file(file, rules, errors) }
      Result.new(root: @root, files: targeted, offenses: offenses.sort_by { |o| [o.path, o.line, o.column] }, errors:)
    end

    private

    def discover
      Dir.glob(PATTERNS, base: @root).sort.uniq.filter_map do |relative_path|
        next if @config.excluded?(relative_path)

        SourceFile.new(File.join(@root, relative_path), root: @root)
      end
    end

    def index_file(index, file, errors)
      if file.instructions?
        nil
      elsif file.parse_errors.any?
        errors << "#{file.relative_path}: skipped, does not parse (#{file.parse_errors.first.message})"
      else
        index.add(file)
      end
    end

    def active_rules(project)
      RULES.select { |rule| @config.enabled?(rule) && selected?(rule) }
           .map { |rule| rule.new(project, @config.rule_options(rule.id)) }
    end

    def selected?(rule)
      return true if @only.nil? || @only.empty?

      @only.any? { |pattern| rule.id == pattern || rule.id.start_with?("#{pattern}/") }
    end

    def targeted?(file)
      return false if file.parse_errors.any?
      return true if @targets.empty?

      @targets.any? { |target| under?(file, target) }
    end

    def under?(file, target) = file.relative_path == target || file.relative_path.start_with?("#{target}/")

    def reject_unmatched_targets(files)
      unmatched = @required.reject { |target| files.any? { |file| under?(file, target) } }
      return if unmatched.empty?

      raise Error, "no files to check under #{unmatched.join(", ")} (paths are relative to the root #{@root}; " \
                   "excluded paths are not checked)"
    end

    def check_file(file, rules, errors)
      offenses = rules.select { |rule| rule.instructions? == file.instructions? && rule.applies_to?(file) }.flat_map do |rule|
        rule.check(file).reject { |offense| file.disabled?(offense.rule_id, offense.line) }
      rescue StandardError => e
        errors << "#{file.relative_path}: #{rule.class.id} crashed: #{e.class}: #{e.message} (#{e.backtrace&.first})"
        []
      end
      drop_superseded(offenses)
    end

    def drop_superseded(offenses)
      superseding = offenses.select { |offense| rule_class(offense.rule_id).supersedes.any? }
      return offenses if superseding.empty?

      offenses.reject do |offense|
        superseding.any? do |winner|
          rule_class(winner.rule_id).supersedes.include?(offense.rule_id) &&
            (winner.line..winner.end_line).cover?(offense.line)
        end
      end
    end

    def rule_class(id) = RULES.find { |rule| rule.id == id }

    def relative(target)
      path = File.expand_path(target, @root)
      return if path == @root
      raise Error, "#{target} is outside the root #{@root}" unless path.start_with?("#{@root}/")

      path.delete_prefix("#{@root}/")
    end
  end
end
