# frozen_string_literal: true

require "json"
require "digest"

module Rubyslop
  module Formatters
    LETTER = { error: "E", warning: "W", info: "I" }.freeze

    module_function

    def for(name)
      formats = { "text" => Text, "summary" => Summary, "json" => Json, "sarif" => Sarif, "codeclimate" => CodeClimate }
      formats.fetch(name) { raise Error, "unknown format #{name.inspect} (#{formats.keys.join(', ')})" }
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
    module Sarif
      LEVEL = { error: "error", warning: "warning", info: "note" }.freeze

      module_function

      def render(result, io)
        rules = RULES.sort_by(&:id)
        io.puts JSON.pretty_generate(
          "$schema" => "https://json.schemastore.org/sarif-2.1.0.json",
          "version" => "2.1.0",
          "runs" => [{
            "tool" => { "driver" => driver(rules) },
            "results" => result.offenses.reject(&:fixed).map { |offense| result_for(offense, rules) }
          }]
        )
      end

      def driver(rules)
        {
          "name" => "rubyslop",
          "version" => VERSION,
          "informationUri" => "https://github.com/FistOfTheNorthStar/rubyslop",
          "rules" => rules.map do |rule|
            { "id" => rule.id, "shortDescription" => { "text" => rule.summary },
              "defaultConfiguration" => { "level" => LEVEL.fetch(rule.severity) } }
          end
        }
      end

      def result_for(offense, rules)
        {
          "ruleId" => offense.rule_id,
          "ruleIndex" => rules.index { |rule| rule.id == offense.rule_id },
          "level" => LEVEL.fetch(offense.severity),
          "message" => { "text" => offense.message },
          "locations" => [{
            "physicalLocation" => {
              "artifactLocation" => { "uri" => offense.path, "uriBaseId" => "%SRCROOT%" },
              "region" => { "startLine" => offense.line, "startColumn" => offense.column, "endLine" => offense.end_line }
            }
          }]
        }
      end
    end

    module CodeClimate
      SEVERITY = { error: "major", warning: "minor", info: "info" }.freeze

      module_function

      # IMPORTANT: Fingerprints leave out line numbers so GitLab doesn't report a finding as new when code above it moves.
      def render(result, io)
        seen = Hash.new(0)
        issues = result.offenses.reject(&:fixed).map do |offense|
          key = [offense.rule_id, offense.path, offense.message]
          seen[key] += 1
          {
            "type" => "issue",
            "check_name" => offense.rule_id,
            "description" => "#{offense.rule_id}: #{offense.message}",
            "categories" => ["Bug Risk"],
            "severity" => SEVERITY.fetch(offense.severity),
            "fingerprint" => Digest::SHA256.hexdigest([*key, seen[key]].join("\0")),
            "location" => { "path" => offense.path, "lines" => { "begin" => offense.line, "end" => offense.end_line } }
          }
        end
        io.puts JSON.pretty_generate(issues)
      end
    end
  end
end
