# frozen_string_literal: true

module Rubyslop
  class Project
    attr_reader :root, :config, :index

    def initialize(root:, config:, index:, rails_version: nil)
      @root = root
      @config = config
      @index = index
      @rails_version = Gem::Version.new(rails_version) if rails_version
    end

    def rails_version
      return @rails_version if defined?(@rails_version)

      lockfile = File.join(root, "Gemfile.lock")
      version = File.exist?(lockfile) && File.read(lockfile)[/^    rails \(([\d.]+)\)/, 1]
      @rails_version = version ? Gem::Version.new(version) : nil
    end

    def rails_at_least?(version)
      !rails_version.nil? && rails_version >= Gem::Version.new(version)
    end
  end
end
