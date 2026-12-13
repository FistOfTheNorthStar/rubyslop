# rubyslop

Opinionated Prism-based analyzer for Ruby 3 / Rails 8. See README.md for rules and usage.

## Environment

The shell's default Ruby is 2.7 (RVM). Prefix every Ruby command with:

```sh
export PATH=~/.rvm/rubies/ruby-3.4.12/bin:~/.rvm/gems/ruby-3.4.12/bin:$PATH GEM_HOME=~/.rvm/gems/ruby-3.4.12 GEM_PATH=~/.rvm/gems/ruby-3.4.12:~/.rvm/gems/ruby-3.4.12@global
```

## Checks

Run both before calling a change done: `bundle exec rspec` (after `bundle install` in a fresh worktree) and
`exe/rubyslop .`.

## Working on rules

- A rule is a `Rubyslop::Rule` subclass in `lib/rubyslop/rules/<group>.rb` with `meta id:, severity:, summary:`,
  optional `applies_to?(file)`, and `check(file)` returning offenses. Cross-file facts come from `index`
  (`lib/rubyslop/index.rb`); RSpec structure helpers live in `lib/rubyslop/rspec_dsl.rb`. `Instructions/*` rules
  read Markdown (CLAUDE.md, AGENTS.md, `.claude/{rules,skills,agents,commands}`) and include `InstructionRule`.
- Every rule needs a spec with a flagged case and a "leaves this alone" case (`spec/rubyslop/*_spec.rb`,
  helper `offenses(rule_id, source, path:, others:)`).
- Measure precision on `../admin` (read-only; never edit it from here): `exe/rubyslop ../admin -f summary`,
  then read the findings. A false positive found there gets fixed and gets a regression example.
- `exe/rubyslop .` must stay at 0 offenses. That includes the comment policy: write no comments
  except `# why:` ones that give a non-obvious reason or gotcha, and machine instructions.
- A correctable rule passes `correction: Correction.new(start_offset:, end_offset:, replacement:)`
  (byte offsets) to `offense`; `--fix` applies them.
- `sandbox/` is a Rails 8.1 app for trying rules; it is excluded when scanning this repo.
- `corpus/*.patch` are agent-written features for `sandbox/` (see corpus/README.md); apply them to a copy and
  re-run rules there to check both false positives and misses.
- Never commit anything derived from `../admin` code beyond the measurement notes in README.md: this repo is
  on GitHub.
