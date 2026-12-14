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

    def routes
      @routes ||= begin
        application = index.config_file("config/application.rb")
        api_only = application && application.source.match?(/^\s*config\.api_only\s*=\s*true/)
        Routes.new(index.config_files.select { |file| file.relative_path.match?(%r{config/routes(\.rb|/)}) }, api_only:,
                   inflections: index.config_file("config/initializers/inflections.rb"))
      end
    end

    TEXT_FILES = ["**/*.{yml,yaml,erb,haml,slim,js,json,sh,toml}", "**/.env*", "**/Dockerfile*", "**/Procfile*"].freeze

    TEXT_MATCH = File::FNM_PATHNAME | File::FNM_DOTMATCH | File::FNM_EXTGLOB

    def text_word?(word)
      @text_words ||= text_files.each_with_object(Set.new) do |path, words|
        File.read(path).scrub.scan(SourceFile::SNAKE_WORD) { words << Regexp.last_match(0) }
      end
      @text_words.include?(word)
    end

    def template?(controller, action)
      Dir.glob(File.join(root, "app/views", controller, "#{action}.*")).any?
    end

    def rails_at_least?(version)
      !rails_version.nil? && rails_version >= Gem::Version.new(version)
    end

    private

    def text_files
      return [] unless File.directory?(root)

      files = []
      Find.find(root) do |path|
        relative = path.delete_prefix("#{root}/")
        if File.directory?(path)
          Find.prune if path != root && skipped_directory?(path, relative)
        elsif File.file?(path) && !config.excluded?(relative) &&
              TEXT_FILES.any? { |pattern| File.fnmatch?(pattern, relative, TEXT_MATCH) }
          files << path
        end
      end
      files
    end

    # why: Worktrees and other nested checkouts hold older copies of the code, so their words would make a
    # renamed identifier look like it still exists.
    def skipped_directory?(path, relative)
      File.basename(path) == "node_modules" || File.exist?(File.join(path, ".git")) || config.excluded?("#{relative}/")
    end
  end
end
