# frozen_string_literal: true

module Rubyslop
  class SourceFile
    DISABLE_PATTERN = %r{rubyslop:disable(?<next>-next-line)?\s+(?<rules>[\w/, ]+)}

    attr_reader :path, :relative_path, :source

    def initialize(path, root: nil, source: nil)
      @path = path
      @relative_path = root ? path.delete_prefix("#{root.chomp('/')}/") : path
      @source = source || File.read(path)
    end

    INSTRUCTIONS = %r{(\A|/)(CLAUDE(\.local)?|AGENTS)\.md\z|(\A|/)\.claude/(rules|skills|agents|commands)/.+\.md\z}

    def instructions? = relative_path.match?(INSTRUCTIONS)

    def result = @result ||= Prism.parse(instructions? ? "" : source, filepath: path)
    def ast = result.value
    def comments = result.comments
    def parse_errors = result.errors
    def lines = @lines ||= source.lines

    def line_offset(number)
      @line_offsets ||= lines.each_with_object([0]) { |line, offsets| offsets << (offsets.last + line.bytesize) }
      @line_offsets.fetch(number - 1, source.bytesize)
    end

    def blank_line?(number)
      number >= 1 && number <= lines.size && lines[number - 1].strip.empty?
    end

    SNAKE_WORD = /[A-Za-z_][A-Za-z0-9]*_[A-Za-z0-9_]*[?!]?/

    def code_words
      @code_words ||= begin
        code = source.b
        comments.each do |comment|
          location = comment.location
          code[location.start_offset...location.end_offset] = " " * (location.end_offset - location.start_offset)
        end
        code.force_encoding(Encoding::UTF_8).scrub.scan(SNAKE_WORD).to_set
      end
    end

    def code_lines
      return 0 if instructions?

      lines.count { |line| !line.strip.empty? && !line.lstrip.start_with?("#") }
    end

    def spec? = relative_path.match?(%r{(\A|/)spec/.+_spec\.rb\z})
    def test_code? = relative_path.match?(%r{(\A|/)(spec|test)/})
    def controller? = relative_path.match?(%r{(\A|/)app/controllers/})
    def service? = relative_path.match?(%r{(\A|/)app/services/})

    def spec_type
      dir = relative_path[%r{(?:\A|/)spec/([^/]+)/}, 1]
      dir&.delete_suffix("s")&.to_sym
    end

    def disabled?(rule_id, line)
      ids = disables[line]
      !ids.nil? && (ids.include?("all") || ids.include?(rule_id))
    end

    private

    def disables
      @disables ||= directives.each_with_object({}) do |(text, number), map|
        match = DISABLE_PATTERN.match(text) or next
        line = number + (match[:next] ? 1 : 0)
        (map[line] ||= []).concat(match[:rules].split(/[,\s]+/).reject(&:empty?))
      end
    end

    def directives
      return lines.each_with_index.map { |line, index| [line, index + 1] } if instructions?

      comments.map { |comment| [comment.slice, comment.location.start_line] }
    end
  end
end
