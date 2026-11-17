# frozen_string_literal: true

require "yaml"

module Rubyslop
  class Config
    FILE_NAME = ".rubyslop.yml"
    DEFAULT_EXCLUDE = %w[
      vendor/** node_modules/** tmp/** log/** coverage/** public/** bin/** .git/**
      db/schema.rb db/*_schema.rb sandbox/**
    ].freeze

    attr_reader :data

    def self.load(root)
      path = File.join(root, FILE_NAME)
      new(File.exist?(path) ? (YAML.safe_load_file(path) || {}) : {})
    end

    def initialize(data = {})
      @data = data
    end

    def excluded?(relative_path)
      exclude_patterns.any? do |pattern|
        if pattern.end_with?("/**")
          relative_path.start_with?(pattern.delete_suffix("**"))
        else
          File.fnmatch?(pattern, relative_path, File::FNM_PATHNAME | File::FNM_EXTGLOB)
        end
      end
    end

    def rule_options(rule_id)
      data.dig("rules", rule_id) || {}
    end

    def enabled?(rule_class)
      rule_options(rule_class.id).fetch("enabled", true)
    end

    def fail_level
      (data["fail_level"] || "error").to_sym
    end

    private

    def exclude_patterns
      @exclude_patterns ||= DEFAULT_EXCLUDE + Array(data["exclude"])
    end
  end
end
