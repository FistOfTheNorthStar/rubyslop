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
      targets += changed_files(root, options[:changed]) if options[:changed]
      return report_nothing_changed if options[:changed] && targets.empty?

      config = Config.load(File.expand_path(root))
      formatter = Formatters.for(options[:format])
      result = Runner.new(root:, targets:, only: options[:only], config:).run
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
        opts.on("-f", "--format FORMAT", "text (default), summary, json") { |format| options[:format] = format }
        opts.on("--only RULES", Array, "Rule ids or groups, e.g. Spec,Errors/SwallowedException") { |list| options[:only] = list }
        opts.on("--changed [REF]", "Only files changed against REF (default HEAD), plus untracked files") do |ref|
          options[:changed] = ref || "HEAD"
        end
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

    def changed_files(root, ref)
      diff, status = Open3.capture2("git", "-C", root, "diff", "--name-only", "--diff-filter=d", ref)
      raise Error, "git diff against #{ref} failed" unless status.success?

      untracked, = Open3.capture2("git", "-C", root, "ls-files", "--others", "--exclude-standard")
      (diff.lines + untracked.lines).map(&:strip).select { |path| path.end_with?(".rb") }.uniq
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
