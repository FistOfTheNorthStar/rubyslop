# frozen_string_literal: true

require "optparse"
require "open3"

module Rubyslop
  class CLI
    def initialize(out: $stdout, err: $stderr)
      @out = out
      @err = err
    end

    def run(argv)
      options = parse(argv.dup)
      return 0 if options[:done]

      root = options[:root] || Dir.pwd
      targets = options[:paths]
      if options[:root].nil? && targets.size == 1 && File.directory?(targets.first) &&
         File.exist?(File.join(targets.first, "Gemfile"))
        root = targets.first
        targets = []
      end
      changed = changed_lines(root, options[:changed]) if options[:changed]
      return report_nothing_changed if changed && changed.empty? && targets.empty?

      config = Config.load(File.expand_path(root))
      formatter = Formatters.for(options[:format])
      result = Runner.new(root:, targets:, changed_paths: changed&.keys || [], only: options[:only], config:).run
      result = only_changed_lines(result, changed) if changed && !options[:all_lines]
      result = fix(result) if options[:fix]
      formatter.render(result, @out)
      result.errors.each { |message| @err.puts "rubyslop: #{message}" }
      exit_code(result, options[:fail_level] || config.fail_level)
    rescue Error, OptionParser::ParseError => e
      @err.puts "rubyslop: #{e.message}"
      2
    end

    private

    def parse(argv)
      options = { format: "text", paths: [] }
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: rubyslop [options] [PROJECT_DIR | PATH ...]"
        opts.on("-r", "--root DIR", "Project root (default: current directory)") { |dir| options[:root] = dir }
        opts.on("-f", "--format FORMAT", "text (default), summary, json, sarif, codeclimate") { |format| options[:format] = format }
        opts.on("--only RULES", Array, "Rule ids or groups, e.g. Spec,Errors/SwallowedException") { |list| options[:only] = list }
        opts.on("--changed [REF]", "Only lines changed since the merge base with REF (default HEAD), " \
                                   "plus untracked files") do |ref|
          options[:changed] = ref || "HEAD"
        end
        opts.on("--all-lines", "With --changed, report every offense in the changed files") { options[:all_lines] = true }
        opts.on("--fail-level LEVEL", "error (default), warning, info, none") { |level| options[:fail_level] = level.to_sym }
        opts.on("-a", "--fix", "Apply corrections (e.g. delete unmarked comments) in place") { options[:fix] = true }
        opts.on("--list-rules", "List rules and exit") do
          list_rules
          options[:done] = true
        end
        opts.on("-v", "--version") do
          @out.puts VERSION
          options[:done] = true
        end
      end
      options[:paths] = parser.parse(argv)
      options
    end

    def list_rules
      RULES.sort_by(&:id).each do |rule|
        @out.puts format("%-32s %-8s %s", rule.id, rule.severity, rule.summary)
      end
    end

    def changed_lines(root, ref)
      # why: diff.noprefix, diff.mnemonicPrefix and core.quotePath change the "+++ b/path" lines parse_hunks reads.
      diff, status = Open3.capture2("git", "-C", root, "-c", "core.quotePath=false", "diff", "-U0", "--no-color",
                                    "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--relative",
                                    "--diff-filter=d", "--merge-base", ref)
      raise Error, "git diff against the merge base with #{ref} failed" unless status.success?

      changed = parse_hunks(diff)
      untracked, = Open3.capture2("git", "-C", root, "-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard")
      untracked.lines.map(&:strip).each { |path| changed[path] = nil }
      changed.select { |path, _| ruby_path?(path) }
    end

    def parse_hunks(diff)
      changed = {}
      path = nil
      diff.each_line do |line|
        if line.start_with?("+++ ")
          path = line.start_with?("+++ b/") ? line[6..].chomp : nil
          changed[path] ||= Set.new if path
        elsif path && (hunk = line.match(/\A@@ -\S+ \+(\d+)(?:,(\d+))? @@/))
          start = hunk[1].to_i
          changed[path].merge(start...(start + (hunk[2] || 1).to_i))
        end
      end
      changed
    end

    def ruby_path?(path)
      path.end_with?(".rb", ".rake", ".gemspec") || %w[Gemfile gems.rb].include?(File.basename(path)) ||
        path.match?(SourceFile::INSTRUCTIONS)
    end

    def only_changed_lines(result, changed)
      result.with(offenses: result.offenses.select do |offense|
        lines = changed[offense.path]
        !changed.key?(offense.path) || lines.nil? || (offense.line..offense.end_line).any? { |line| lines.include?(line) }
      end)
    end

    def report_nothing_changed
      @out.puts "No changed Ruby files."
      0
    end

    def fix(result)
      fixed = Set.new
      result.offenses.select(&:correctable?).group_by(&:path).each do |path, offenses|
        full_path = File.join(result.root, path)
        source = File.read(full_path)
        corrected, applied = Corrector.apply(source, offenses.map(&:correction))
        File.write(full_path, corrected) unless applied.empty?
        offenses.each { |offense| fixed << offense if applied.include?(offense.correction) }
      end
      result.with(offenses: result.offenses.map { |offense| fixed.include?(offense) ? offense.with(fixed: true) : offense })
    end

    def exit_code(result, fail_level)
      remaining = result.offenses.reject(&:fixed)
      return 0 if fail_level == :none || remaining.empty?

      threshold = SEVERITIES.index(fail_level) or raise Error, "unknown fail level #{fail_level}"
      remaining.map(&:severity_rank).max >= threshold ? 1 : 0
    end
  end
end
