# frozen_string_literal: true

require "json"

module Rubyslop
  module Formatters
    LETTER = { error: "E", warning: "W", info: "I" }.freeze

    module_function

    def for(name)
      { "text" => Text, "summary" => Summary, "json" => Json }.fetch(name) do
        raise Error, "unknown format #{name.inspect} (text, summary, json)"
      end
    end

    def counts_by_rule(result)
      result.offenses.group_by(&:rule_id).transform_values(&:size).sort_by { |rule, count| [-count, rule] }
    end

    def totals_line(result)
      by_severity = result.offenses.group_by(&:severity).transform_values(&:size)
      parts = SEVERITIES.reverse.filter_map { |severity| "#{by_severity[severity]} #{severity}" if by_severity[severity] }
      files = result.offenses.map(&:path).uniq.size
      fixed = result.offenses.count(&:fixed)
      correctable = result.offenses.count { |offense| offense.correctable? && !offense.fixed }
      "#{result.offenses.size} offenses in #{files} of #{result.files.size} files" +
        (parts.empty? ? "" : " (#{parts.join(', ')})") +
        (fixed.positive? ? ", #{fixed} fixed" : "") +
        (correctable.positive? ? ", #{correctable} fixable with --fix" : "")
    end

    module Text
      module_function

      def render(result, io)
        result.offenses.each do |offense|
          io.puts "#{offense.path}:#{offense.line}:#{offense.column}: #{LETTER[offense.severity]} " \
                  "#{offense.fixed ? '[fixed] ' : ''}#{offense.rule_id}: #{offense.message}"
        end
        io.puts if result.offenses.any?
        io.puts Formatters.totals_line(result)
      end
    end

    module Summary
      module_function

      def render(result, io)
        kloc = result.code_lines / 1000.0
        io.puts "rubyslop #{VERSION}: #{result.files.size} files, #{result.code_lines} lines of code"
        io.puts
        io.puts format("%-34s %6s %9s", "Rule", "Count", "per KLOC")
        Formatters.counts_by_rule(result).each do |rule, count|
          io.puts format("%-34s %6d %9.2f", rule, count, kloc.zero? ? 0 : count / kloc)
        end
        io.puts
        io.puts "Most offenses:"
        result.offenses.group_by(&:path).sort_by { |path, list| [-list.size, path] }.first(10).each do |path, list|
          io.puts format("  %4d  %s", list.size, path)
        end
        io.puts
        io.puts Formatters.totals_line(result)
      end
    end

    module Json
      module_function

      def render(result, io)
        io.puts JSON.pretty_generate(
          version: VERSION,
          files: result.files.size,
          code_lines: result.code_lines,
          summary: Formatters.counts_by_rule(result).to_h,
          offenses: result.offenses.map(&:to_h),
          errors: result.errors
        )
      end
    end
  end
end
