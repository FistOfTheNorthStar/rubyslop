# frozen_string_literal: true

require "prism"
require "set"
require "find"

module Rubyslop
  class Error < StandardError; end

  RULES = []
end

require_relative "rubyslop/version"
require_relative "rubyslop/ast"
require_relative "rubyslop/offense"
require_relative "rubyslop/source_file"
require_relative "rubyslop/config"
require_relative "rubyslop/index"
require_relative "rubyslop/routes"
require_relative "rubyslop/project"
require_relative "rubyslop/rule"
require_relative "rubyslop/rspec_dsl"
Dir[File.join(__dir__, "rubyslop/rules/*.rb")].sort.each { |rule_file| require rule_file }
require_relative "rubyslop/runner"
require_relative "rubyslop/formatters"
require_relative "rubyslop/cli"
