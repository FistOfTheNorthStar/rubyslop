# frozen_string_literal: true

module Rubyslop
  module Rules
    module CommentRule
      SKIP = /\A#\s*(rubocop:|rubyslop:|frozen_string_literal|encoding:|typed:|@|:nodoc:|-\*-|!|=+\z|-+\z)/i
      DEFAULT_PATHS = %w[app/ lib/ spec/ test/].freeze

      def applies_to?(file)
        paths = options.fetch("paths", DEFAULT_PATHS)
        paths.any? { |prefix| file.relative_path.start_with?(prefix) || file.relative_path.include?("/#{prefix}") }
      end

      private

      def comment_blocks(file)
        blocks = []
        file.comments.each do |comment|
          line = comment.location.start_line
          next unless file.lines[line - 1]&.lstrip&.start_with?("#")
          next if comment.slice.match?(SKIP)

          if blocks.last && blocks.last.last.location.start_line == line - 1
            blocks.last << comment
          else
            blocks << [comment]
          end
        end
        blocks
      end

      def text(comment) = comment.slice.sub(/\A#+\s?/, "").strip
    end

    class NarratingComment < Rule
      include CommentRule

      meta id: "Comments/NarratingComment", severity: :warning,
           summary: "Comment restates the next line of code"

      STOPWORDS = %w[
        a an the to of and or for if is are be it its this that these those with in on at by from as
        we our us new then else when all any each into out up via so do does just now here there them
        their which what given current currently based using use
      ].to_set.freeze

      SYNONYMS = {
        "check" => "if", "unless" => "if", "whether" => "if", "verify" => "if", "ensure" => "if",
        "iterate" => "each", "loop" => "each", "through" => "each", "over" => "each", "map" => "each",
        "initialize" => "new", "instantiate" => "new", "build" => "new", "create" => "new",
        "get" => "find", "fetch" => "find", "retrieve" => "find", "load" => "find", "lookup" => "find",
        "look" => "find", "query" => "find", "where" => "find", "find_by" => "find",
        "assign" => "set", "store" => "set", "persist" => "save", "update" => "save",
        "raise" => "raise", "throw" => "raise", "error" => "raise",
        "render" => "render", "respond" => "render", "redirect" => "redirect_to"
      }.freeze

      def check(file)
        comment_blocks(file).filter_map do |block|
          next unless block.size == 1

          comment = block.first
          next if text(comment).split.size < 2

          words = meaningful_words(text(comment))
          next if words.size < 2 || words.size > 8

          code = next_code_line(file, comment.location.start_line)
          next unless code

          tokens = code_tokens(code)
          matched = words.count { |word| tokens.any? { |token| same_word?(word, token) } }
          offense(file, comment) if matched == words.size || (words.size >= 4 && matched >= words.size - 1)
        end
      end

      private

      def meaningful_words(text)
        split_words(text).reject { |word| STOPWORDS.include?(word) || word.length < 2 }.map { |word| canonical(word) }
      end

      def code_tokens(line)
        tokens = split_words(line.gsub(/(["']).*?\1/, " ")).map { |word| canonical(word) }
        tokens << "set" if line.match?(/[^=!<>]=[^=~>]/)
        tokens << "if" if line.match?(/\b(if|unless|case|when)\b|\?/)
        tokens << "each" if line.match?(/\.(each|map|select|reject|find_each|filter_map|flat_map)\b/)
        tokens << "new" if line.match?(/\.(new|create!?|build)\b/)
        tokens << "find" if line.match?(/\.(find\w*|where|first|last|fetch|get|dig|pluck)\b/)
        tokens << "save" if line.match?(/\.(save|update|update!|save!)\b/)
        tokens
      end

      def split_words(text)
        text.gsub(/([a-z])([A-Z])/, '\1 \2').downcase.split(/[^a-z0-9]+/).reject(&:empty?)
      end

      def canonical(word)
        SYNONYMS.fetch(word) { SYNONYMS.fetch(stem(word), stem(word)) }
      end

      def stem(word)
        word.sub(/ies\z/, "y").sub(/(ing|ed|es|s)\z/, "").then { |stemmed| stemmed.length >= 3 ? stemmed : word }
      end

      def same_word?(word, token)
        return true if word == token

        shortest = [word.length, token.length].min
        shortest >= 4 && word[0, [shortest, 5].min] == token[0, [shortest, 5].min]
      end

      def next_code_line(file, comment_line)
        file.lines[comment_line..].to_a.each do |line|
          stripped = line.strip
          next if stripped.empty?
          return nil if stripped.start_with?("#") || stripped.match?(/\A(end|\}|\])\b/)

          return stripped
        end
        nil
      end
    end

    class Unmarked < Rule
      meta id: "Comments/Unmarked", severity: :warning,
           summary: "Comment is neither marked `# why:` nor a machine instruction",
           supersedes: %w[Comments/NarratingComment Comments/AiVoice Comments/StaleReference]

      DEFAULT_MARKERS = ["why:"].freeze
      MACHINE = [
        /\A#!/,
        /\A#\s*-\*-.*-\*-\s*\z/,
        /\A#\s*(?:frozen_string_literal|encoding|coding|warn_indent|warn_past_scope|shareable_constant_value):/i,
        /\A#\s*typed:\s*\w+/,
        /\A#\s*(?:rubocop|standard|rubyslop|erblint|haml-lint|steep):/,
        /\A#\s*:(?:nocov|nodoc|reek|yields|markup|stopdoc|startdoc|enddoc):/,
        /\A#\s*:reek:/,
        /\A#\s*nosemgrep\b/,
        /\A#\s*rbs_inline:/,
        /\A#:\s/,
        /\A#\s*@(?:rbs|type)\b/,
        /\A#\s*(?:simplecov|brakeman|bundler-audit):/i
      ].freeze
      YARD_TAG = /\A#\s*@\w+/

      def check(file)
        full_line, trailing = file.comments.partition { |comment| own_line?(file, comment) }
        trailing.reject { |comment| keep?(comment) }.map { |comment| trailing_offense(file, comment) } +
          line_blocks(full_line).flat_map { |block| block_offenses(file, block) }
      end

      private

      def markers = options.fetch("markers", DEFAULT_MARKERS)

      def extra_patterns
        @extra_patterns ||= options.fetch("keep_patterns", []).map { |source| Regexp.new(source) }
      end

      def own_line?(file, comment)
        line = file.lines[comment.location.start_line - 1].to_s
        line.lstrip.start_with?("#", "=begin")
      end

      def marked?(comment)
        body = comment.slice.sub(/\A(?:#+|=begin)\s*/, "")
        markers.any? { |marker| body.start_with?(marker) }
      end

      def machine?(comment)
        text = comment.slice.strip
        (MACHINE + extra_patterns).any? { |pattern| text.match?(pattern) }
      end

      def keep?(comment) = marked?(comment) || machine?(comment)

      def last_line(comment)
        location = comment.location
        comment.slice.end_with?("\n") ? location.end_line - 1 : location.end_line
      end

      def line_blocks(comments)
        comments.slice_when { |previous, current| current.location.start_line != last_line(previous) + 1 }.to_a
      end

      # why: A marker keeps its line and the rest of the block below it, so a marked paragraph survives whole.
      def block_offenses(file, block)
        return [] if options["keep_yard"] && block.any? { |comment| comment.slice.match?(YARD_TAG) }

        marked = false
        kept = block.map { |comment| (marked ||= marked?(comment)) || machine?(comment) }
        block.zip(kept).slice_when { |(_, previous), (_, current)| previous != current }
             .reject { |run| run.first.last }
             .map { |run| run_offense(file, run.map(&:first)) }
      end

      def run_offense(file, run)
        first = run.first.location.start_line
        last = last_line(run.last)
        finish = last + 1
        finish += 1 if file.blank_line?(finish) && (first == 1 || file.blank_line?(first - 1))
        correction = Correction.new(start_offset: file.line_offset(first), end_offset: file.line_offset(finish),
                                    replacement: "")
        size = last - first + 1
        message = "#{size > 1 ? "#{size}-line comment" : 'Comment'} is #{reason}"
        message += ". The file has no code, so delete the file" if AST.statements(file.ast.statements).empty?
        offense(file, run.first, message, correction:, end_line: last)
      end

      def trailing_offense(file, comment)
        start = comment.location.start_offset
        start -= 1 while start.positive? && [" ", "\t"].include?(file.source.byteslice(start - 1, 1))
        correction = Correction.new(start_offset: start, end_offset: comment.location.end_offset, replacement: "")
        offense(file, comment, "Trailing comment is #{reason}", correction:)
      end

      def reason
        "not marked `# #{markers.first}` and not a machine instruction; delete it, or mark it if it must stay"
      end
    end

    class StaleReference < Rule
      include CommentRule

      meta id: "Comments/StaleReference", severity: :warning,
           summary: "Comment names an identifier that no longer exists"

      REFERENCE = %r{(?<![\w/.:"'-])[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]*[?!]?(?![\w/"'-]|\.\w)}

      def check(file)
        offenses = []
        file.comments.each do |comment|
          next if Unmarked::MACHINE.any? { |pattern| comment.slice.strip.match?(pattern) }

          comment.slice.gsub(%r{\S+://\S+|\S*/\S+}, " ").scan(REFERENCE) do
            word = Regexp.last_match(0)
            next if word.include?("__") || known?(word)

            renamed = renamed_to(word, file.code_words) or next
            offenses << offense(file, comment, "`#{word}` doesn't exist anywhere in the project; it looks like it " \
                                               "became `#{renamed}`. Update the comment or delete it")
          end
        end
        offenses
      end

      private

      def known?(word)
        base = word.delete_suffix("?").delete_suffix("!")
        [word, base, base.delete_suffix("s")].any? { |candidate| index.word?(candidate) || project.text_word?(candidate) }
      end

      # why: Only renames count. A comment naming a gem or framework API is absent from the project too, but it
      # rarely sits next to an identifier that is the same name with a word dropped or a letter or two changed.
      def renamed_to(word, identifiers)
        target = word.downcase.delete_suffix("?").delete_suffix("!")
        parts = target.split("_")
        identifiers.find do |identifier|
          candidate = identifier.downcase.delete_suffix("?").delete_suffix("!")
          next false if candidate == target || candidate.size < 6

          candidate_parts = candidate.split("_")
          dropped_prefix = parts.size > candidate_parts.size && parts.last(candidate_parts.size) == candidate_parts
          dropped_prefix || (target.size >= 8 && target.delete_suffix("s") != candidate.delete_suffix("s") &&
                             distance(target, candidate) <= 2)
        end
      end

      def distance(left, right)
        previous = (0..right.size).to_a
        left.each_char.with_index(1) do |left_char, row|
          current = [row]
          right.each_char.with_index(1) do |right_char, column|
            current << [previous[column] + 1, current[column - 1] + 1,
                        previous[column - 1] + (left_char == right_char ? 0 : 1)].min
          end
          previous = current
        end
        previous.last
      end
    end

    class AiVoice < Rule
      include CommentRule

      meta id: "Comments/AiVoice", severity: :warning,
           summary: "Comment is written to a reader of a chat, not a maintainer of the code"

      PATTERNS = {
        /\bin a real(?:[- ]world)? (app|application|implementation|project|system|scenario|world)\b/i =>
          "\"in a real app\": this is the real app",
        /\bin (?:a )?production(?: environment)?,? (?:you|we)(?:'d| would| should| might| may| could)\b/i =>
          "describes what production code would do instead of doing it",
        /\bfor (?:simplicity|demonstration|demo purposes|the sake of (?:simplicity|this example|brevity))\b/i =>
          "admits a shortcut instead of fixing it",
        /\bthis is a (?:simplified|basic|placeholder|mock|stub|naive|minimal) (?:version|implementation|approach|example)\b/i =>
          "admits a shortcut instead of fixing it",
        /\b(?:you|we) (?:may|might|could) (?:want|need) to\b/i => "addresses the reader with a suggestion",
        /\b(?:replace|swap) (?:this|it)? ?with (?:your|an? actual|the actual|real)\b/i => "placeholder left for the reader",
        /\b(?:adjust|modify|customi[sz]e|tweak|extend) (?:this |these )?(?:as needed|accordingly|to (?:fit|suit|match) your)\b/i =>
          "addresses the reader with a suggestion",
        /\badd (?:more|additional|other) .{1,40} (?:as needed|here)\b/i => "placeholder left for the reader",
        /\A(?:now )?(?:updated|changed|modified|fixed|refactored|replaced|moved|removed|added)\b(?! by)/i =>
          "describes the edit, not the code; that belongs in the commit message",
        /\A(?:arrange|act|assert)\s*:?\s*\z/i => "Arrange/Act/Assert scaffolding",
        /\Astep \d+\s*[:.)-]/i => "numbered-step narration",
        /\b(?:robust|comprehensive|seamless(?:ly)?|leverag(?:e|es|ing)|enhanced|elegant(?:ly)?)\b/i =>
          "marketing adjective; say what the code does",
        /[\u{1F300}-\u{1FAFF}\u{2705}\u{274C}\u{2728}\u{26A0}\u{2714}\u{2716}]/ => "emoji in a code comment"
      }.freeze

      # why: Step/AAA labels are narration inside a method, but fine as docs on a `def` in a multi-step flow.
      BODY_ONLY = /\A(?:arrange|act|assert|step)\b/i
      DEFINITION = /\A(def|class|module|private|protected|public|attr_\w+|scope|has_\w+|belongs_to)\b/

      def check(file)
        comment_blocks(file).flat_map do |block|
          documents_definition = file.lines[block.last.location.start_line..].to_a
                                     .find { |line| !line.strip.empty? }.to_s.strip.match?(DEFINITION)
          block.each_with_index.filter_map do |comment, position|
            body = text(comment)
            next if documents_definition && body.match?(BODY_ONLY)

            # why: Patterns anchored at \A only make sense where a sentence starts, not on wrapped lines.
            _, reason = PATTERNS.find do |pattern, _|
              (position.zero? || !pattern.source.start_with?("\\A")) && body.match?(pattern)
            end
            offense(file, comment, "#{self.class.summary} (#{reason})") if reason
          end
        end
      end
    end
  end
end
