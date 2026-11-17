# frozen_string_literal: true

module Rubyslop
  module Rules
    class HardcodedSecret < Rule
      meta id: "Security/HardcodedSecret", severity: :error, summary: "Credential written into the source"

      USERINFO = %r{\b[a-z][a-z0-9+.-]*://(?<user>[^\s/:@"']+)(?::(?<password>[^\s/@"']*))?@(?<host>[^\s/:"'?#]+)}i
      QUERY = /[?&](?<key>access_token|api_key|apikey|auth_token|private_token|token|client_secret|secret|password)=(?<value>[^&\s#"']+)/i
      KNOWN = {
        "GitLab token" => /(?<![A-Za-z0-9])gl(?:pat|dt|ptt|rt|oas|cbt|imt|ft)-[0-9A-Za-z_-]{16,}/,
        "GitHub token" => /(?<![A-Za-z0-9])(?:gh[pousr]_[0-9A-Za-z]{30,}|github_pat_[0-9A-Za-z_]{40,})/,
        "Slack token" => /(?<![A-Za-z0-9])xox[abposr]-[0-9A-Za-z-]{10,}/,
        "Slack webhook URL" => %r{hooks\.slack\.com/services/T[0-9A-Z]+/B[0-9A-Z]+/[0-9A-Za-z]{8,}},
        "Stripe live key" => /(?<![A-Za-z0-9])[sr]k_live_[0-9A-Za-z]{16,}/,
        "AWS access key" => /(?<![A-Z0-9])AKIA[0-9A-Z]{16}(?![A-Z0-9])/,
        "private key" => /-----BEGIN [A-Z ]*PRIVATE KEY-----/
      }.freeze
      LOCAL_HOST = /\A(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\]|db|postgres|mysql|redis)\z/
      PLACEHOLDER = /\A(x+|\*+|\.+|user(name)?|pass(word)?|secret|token|changeme|<.*>|\{.*\}|%\{.*\}|\$\{?.*|:\w+|your[_-].*)\z/i

      def applies_to?(file) = !file.test_code?

      def check(file)
        offenses = []
        AST.walk(file.ast) do |node, _|
          next unless node.is_a?(Prism::StringNode)

          kind = secret_kind(node.unescaped) or next
          offenses << offense(file, node, message(file, kind))
        end
        offenses
      end

      private

      def secret_kind(text)
        KNOWN.each { |kind, pattern| return kind if text.match?(pattern) }
        text.scan(USERINFO) { return "credential in URL for #{$~[:host]}" if userinfo_secret?($~) }
        text.scan(QUERY) { return "`#{$~[:key]}=` query parameter" if real_value?($~[:value]) && $~[:value].size >= 8 }
        nil
      end

      def userinfo_secret?(match)
        return false if match[:host].match?(LOCAL_HOST)

        password = match[:password]
        return real_value?(password) if password && !password.empty?

        # IMPORTANT: A Sentry DSN carries only a public key that is meant to ship in client code.
        return false if match[:host].match?(/(\A|\.)sentry\.io\z/)

        match[:user].size >= 20 && real_value?(match[:user])
      end

      def real_value?(value) = !value.match?(PLACEHOLDER)

      def message(file, kind)
        hint = if File.basename(file.relative_path) == "Gemfile"
                 "Use `bundle config set --global <host> <user>:<token>` (or a BUNDLE_<HOST> env var) instead"
               else
                 "Read it from ENV or Rails credentials instead"
               end
        "#{kind.sub(/\A./, &:upcase)} is written into the source. #{hint}, and rotate it: it is in git history"
      end
    end
  end
end
