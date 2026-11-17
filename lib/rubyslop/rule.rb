# frozen_string_literal: true

module Rubyslop
  class Rule
    class << self
      attr_reader :id, :severity, :summary, :supersedes

      # why: A rule that deletes lines makes other rules' findings on them moot; supersedes names those rules.
      def meta(id:, severity:, summary:, supersedes: [])
        @id = id
        @severity = severity
        @summary = summary
        @supersedes = supersedes
        RULES << self
      end
    end

    attr_reader :project, :options

    def initialize(project, options = {})
      @project = project
      @options = options
    end

    def applies_to?(_file) = true

    def check(file)
      raise NotImplementedError, "#{self.class} must implement #check(#{file.class})"
    end

    def severity
      options["severity"]&.to_sym || self.class.severity
    end

    private

    def index = project.index

    def offense(file, node, message = self.class.summary, correction: nil, end_line: nil)
      location = node.respond_to?(:location) ? node.location : node
      Offense.new(
        rule_id: self.class.id,
        severity:,
        message:,
        path: file.relative_path,
        line: location.start_line,
        column: location.start_column + 1,
        end_line:,
        correction:
      )
    end
  end
end
