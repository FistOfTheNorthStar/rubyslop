# frozen_string_literal: true

require_relative "lib/rubyslop/version"

Gem::Specification.new do |spec|
  spec.name = "rubyslop"
  spec.version = Rubyslop::VERSION
  spec.authors = ["Kaarle Kuvik"]
  spec.summary = "Opinionated static analysis for Ruby 3 / Rails 8 that flags low-value code and specs that cannot fail"
  spec.description = <<~DESC
    rubyslop looks for code that reads fine but carries no weight: swallowed errors, narrating
    comments, placeholder values, hollow service objects, outdated Rails idioms, and specs that
    stub the thing they test or assert values they stubbed themselves. It is built on Prism and
    indexes the whole project so rules can check across files.
  DESC
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  spec.files = Dir["lib/**/*.rb", "exe/*", "README.md"]
  spec.bindir = "exe"
  spec.executables = ["rubyslop"]

  spec.add_dependency "prism", ">= 1.2"
end
