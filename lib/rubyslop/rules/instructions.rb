# frozen_string_literal: true

module Rubyslop
  module Rules
    module InstructionRule
      Position = Data.define(:start_line, :start_column)
      FENCE = /\A\s*(```|~~~)/
      CODE_SPAN = /`[^`\n]*`/

      def instructions? = true

      private

      def prose_lines(file)
        fenced = false
        file.lines.each_with_index do |line, index|
          if line.match?(FENCE)
            fenced = !fenced
          elsif !fenced
            yield line.gsub(CODE_SPAN) { |span| " " * span.size }, index + 1
          end
        end
      end

      def code_text(file)
        fenced = false
        file.lines.filter_map do |line|
          if line.match?(FENCE)
            fenced = !fenced
            nil
          else
            fenced ? line : line.scan(CODE_SPAN).join(" ")
          end
        end.join("\n")
      end

      def memory_file?(file) = File.basename(file.relative_path).match?(/\A(CLAUDE(\.local)?|AGENTS)\.md\z/)

      def at(line, column = 0) = Position.new(start_line: line, start_column: column)
    end

    class Shouting < Rule
      include InstructionRule

      meta id: "Instructions/Shouting", severity: :warning,
           summary: "Emphasis in an instruction file makes the agent over-apply the rule; state it plainly with its reason"

      EMPHASIS = /\b(IMPORTANT|CRITICAL|MANDATORY|ABSOLUTELY|STRICTLY|MUST(?: NOT)?|NEVER|ALWAYS|DO NOT|DON'T)\b|!{2,}/
      CAPS_RUN = /\b[A-Z]{2,}(?: [A-Z]{2,}){3,}\b/

      def check(file)
        offenses = []
        prose_lines(file) do |text, number|
          match = EMPHASIS.match(text) || CAPS_RUN.match(text) or next
          offenses << offense(file, at(number, match.begin(0)),
                              "`#{match[0]}`: emphasis makes the agent over-apply this rule. " \
                              "Say it plainly with the reason, or enforce it with a hook if it has no exceptions")
        end
        offenses
      end
    end

    class StallPrompt < Rule
      include InstructionRule

      meta id: "Instructions/StallPrompt", severity: :warning,
           summary: "\"Keep going\" lines cause over-work; give the agent a check that passes or fails instead"

      PHRASES = /\b(keep going|don'?t be lazy|do not be lazy|never give up|don'?t give up|(loop|iterate|continue|keep working) until (it'?s |you'?re |you are )?(done|finished|complete)|(do not|don'?t|never) stop (until|before)|try harder)\b/i

      def check(file)
        offenses = []
        prose_lines(file) do |text, number|
          match = PHRASES.match(text) or next
          offenses << offense(file, at(number, match.begin(0)),
                              "\"#{match[0]}\" tells the agent to keep working without saying when it is done. " \
                              "Name the command whose passing output means done")
        end
        offenses
      end
    end

    class TooLong < Rule
      include InstructionRule

      meta id: "Instructions/TooLong", severity: :info,
           summary: "Instruction file is long enough that rules in it get lost"

      DEFAULT_MAX_LINES = 200

      def applies_to?(file) = memory_file?(file)

      def check(file)
        max = options.fetch("max_lines", DEFAULT_MAX_LINES)
        return [] if file.lines.size <= max

        [offense(file, at(max + 1),
                 "#{file.lines.size} lines (limit #{max}): cut what the agent can find by reading the repo, " \
                 "and move rules for one area to .claude/rules/ with a paths: filter")]
      end
    end

    class NoCheckCommand < Rule
      include InstructionRule

      meta id: "Instructions/NoCheckCommand", severity: :info,
           summary: "Project instructions name no test, lint or build command, so the agent stops when the work looks done"

      TOOLS = /\b(rspec|rake|jest|pytest|vitest|rubocop|eslint|tsc|mypy|clippy|phpunit)\b/
      TASKS = %r{\b(npm|yarn|pnpm|bun|make|go|cargo|mix|gradle|mvn|dotnet|just|rails|bin/\w+)\s+(run\s+)?(test|lint|check|build|typecheck|vet|verify|spec|ci)}
      ROOT_FILES = %w[CLAUDE.md AGENTS.md .claude/CLAUDE.md].freeze

      def applies_to?(file) = ROOT_FILES.include?(file.relative_path)

      def check(file)
        return [] if code_text(file).match?(Regexp.union(TOOLS, TASKS))

        [offense(file, at(1), "No test, lint or build command in a code span: " \
                              "add the command the agent can run to see pass or fail")]
      end
    end
  end
end
