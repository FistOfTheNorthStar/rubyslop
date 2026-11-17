# frozen_string_literal: true

require "rubyslop"
require "tmpdir"

module SlopHelpers
  def offenses(rule_id, source, path: "app/models/thing.rb", others: {}, rails: "8.1.0", options: {})
    files = others.merge(path => source).map { |file_path, code| Rubyslop::SourceFile.new(file_path, source: code) }
    index = Rubyslop::Index.new
    files.each { |file| index.add(file) }
    project = Rubyslop::Project.new(root: "/nonexistent", config: Rubyslop::Config.new, index:, rails_version: rails)
    rule = Rubyslop::RULES.find { |klass| klass.id == rule_id }.new(project, options)
    target = files.last
    rule.applies_to?(target) ? rule.check(target) : []
  end

  def lines_of(found) = found.map(&:line)
end

RSpec.configure do |config|
  config.include SlopHelpers
  config.disable_monkey_patching!
  config.order = :random
end
