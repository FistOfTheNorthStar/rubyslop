# frozen_string_literal: true

module Rubyslop
  SEVERITIES = %i[info warning error].freeze

  # why: Byte ranges rather than line edits, so a trailing comment can be cut without touching the code before it.
  Correction = Data.define(:start_offset, :end_offset, :replacement)

  Offense = Data.define(:rule_id, :severity, :message, :path, :line, :column, :end_line, :correction, :fixed) do
    def initialize(end_line: nil, correction: nil, fixed: false, **fields)
      super(end_line: end_line || fields[:line], correction:, fixed:, **fields)
    end

    def severity_rank = SEVERITIES.index(severity)
    def correctable? = !correction.nil?

    def to_h
      { rule: rule_id, severity: severity.to_s, message:, path:, line:, column:, correctable: correctable?, fixed: }
    end
  end

  module Corrector
    module_function

    def apply(source, corrections)
      bytes = source.b
      applied = []
      boundary = bytes.bytesize + 1
      corrections.sort_by { |correction| -correction.start_offset }.each do |correction|
        next if correction.end_offset > boundary

        bytes[correction.start_offset...correction.end_offset] = correction.replacement.b
        boundary = correction.start_offset
        applied << correction
      end
      [bytes.force_encoding(source.encoding), applied]
    end
  end
end
