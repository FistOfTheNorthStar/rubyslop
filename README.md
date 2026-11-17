# rubyslop

Opinionated static analysis for Ruby 3 / Rails 8. It flags code that reads fine but carries no
weight: errors that disappear, comments that repeat the code, placeholders that shipped, and
specs that cannot fail. Who wrote it (a person or an agent) doesn't matter.

Built directly on [Prism](https://github.com/ruby/prism). Before any rule runs it indexes the whole
project (classes, method visibility, inheritance, mixins, spec helpers), so rules can answer
cross-file questions RuboCop can't, such as "is this method private?", "does anything subclass this?"
and "does this helper assert?".

## Usage

```sh
exe/rubyslop ../admin                 # whole project (a directory with a Gemfile is the root)
exe/rubyslop -f summary ../admin      # counts per rule, per KLOC, worst files
exe/rubyslop -r ../admin app/models   # only some paths (the index still covers everything)
exe/rubyslop -r ../admin --changed origin/main   # files changed on a branch, for MR checks
exe/rubyslop --only Spec,Errors ../admin
exe/rubyslop -f json ../admin
exe/rubyslop --list-rules
exe/rubyslop --fix --only Comments/Unmarked .     # apply corrections in place
```

Exit code: 1 when an offense reaches `--fail-level` (default `error`), 2 on usage errors.

Suppress one line with `# rubyslop:disable Rule/Id` (same line) or
`# rubyslop:disable-next-line Rule/Id`. Project config goes in `.rubyslop.yml`:

```yaml
fail_level: warning
exclude: ["app/legacy/**"]
rules:
  Comments/NarratingComment:
    enabled: false
  Spec/StubsInternalCode:
    allowed_receivers: ["Rails", "Time"]
  Comments/Unmarked:
    markers: ["IMPORTANT:", "WHY:"]     # default: ["IMPORTANT:"]
    keep_patterns: ['\A#\s*billing:']   # extra machine-read comments to keep
    keep_yard: true                     # keep YARD doc blocks (default: false)
```

### Comment policy

`Comments/Unmarked` lets only two kinds of comment stay:

1. **Marked comments**, which start with `# IMPORTANT:`. A marked first line keeps the whole block:
   ```ruby
   # IMPORTANT: Menuez-app returns 404 for archived users,
   # so a missing user is not an error here.
   ```
2. **Machine instructions**:
   - magic comments (`frozen_string_literal`, `encoding`, `shareable_constant_value`, …) and shebangs
   - Sorbet sigils
   - `rubocop:`/`standard:`/`rubyslop:`/`steep:` directives
   - `:nocov:`, `:nodoc:`, `:reek:`
   - rbs-inline (`#:`, `# @rbs`) and Steep (`# @type`) annotations
   - `nosemgrep`

Everything else is removed by `--fix`: narration, history, TODOs, commented-out code, Rails
generator boilerplate. Full-line comments go with their lines, without leaving double blank lines.
Trailing comments are cut back to the end of the code. A file that only held comments ends up
empty, and the message says to delete it. While this rule is on, it replaces
`Comments/NarratingComment` and `Comments/AiVoice` findings on the lines it removes. Marked
comments are still checked by those rules, so being important doesn't excuse being narration.

`--fix` checked on copies of `../admin` (637 comments in 210 files) and `sandbox/` (122 comments):
every changed file still parses, and its token stream, ignoring comments and newlines, is identical
to the original.

## Rules

| Rule | Sev | Flags |
|---|---|---|
| `Errors/SwallowedException` | E | `rescue => e` / `rescue nil` whose body only logs or returns a blank value |
| `Comments/Unmarked` | W | Any comment not marked `# IMPORTANT:` and not a machine instruction (fixable) |
| `Comments/NarratingComment` | W | `# Find the user by id` above `user = User.find(id)` |
| `Comments/AiVoice` | W | "in a real app…", "you may want to…", "Updated to use…", Arrange/Act/Assert, emoji |
| `Placeholder/Value` | W | `"your_api_key_here"`, `https://api.example.com`, `changeme` in shipped code |
| `Placeholder/Unfinished` | W | `# TODO: implement…`; `raise NotImplementedError` in a class nothing subclasses (cross-file) |
| `Ruby/PointlessSafeNavigation` | W | `self&.`, `Model.where(...)&.`, `x && x&.y`, chains of 3+ `&.` |
| `Ruby/BooleanComparison` | I | `user.admin? == true` |
| `Structure/HollowService` | W | Service class whose only method is a one-expression `call` |
| `Rails/RenderWholeRecord` | W | `render json: @user`: every column becomes public API |
| `Rails/BroadAuthSkip` | E | `skip_before_action :authenticate…` without `only:` and without a comment saying why |
| `Rails/OutdatedIdiom` | W | `Rails.application.secrets`, `update_attributes`, `cache_classes`, `to_s(:db)`, `params.require.permit` on Rails 8 |
| `Spec/CannotFail` | E | No assertion; only `not_to raise_error` / `be_present` / `be_a(Hash)`; `expect(x).to eq(x)` |
| `Spec/AssertsStubbedValue` | E | `allow(x).to receive(:y).and_return(1)` then `expect(x.y).to eq 1` |
| `Spec/StubsObjectUnderTest` | E | `allow(subject)`, `allow(described_class)`, `allow_any_instance_of(described_class)` |
| `Spec/StubsInternalCode` | W | Stubs/doubles of the project's own classes (cross-file); stub HTTP, time, randomness instead |
| `Spec/TestsMechanics` | W | `receive(:private_method)` (cross-file), `instance_variable_get`, `assigns`, `send(:private)`, `.ordered` |

## Measuring

Precision is measured by hand against real code: run the tool on a project, read every finding in
the rules that fire least often and a sample of the noisy ones, and fix or drop whatever isn't a
real problem.

First pass on `../admin` (Rails 8.1, 574 files, 21.7k LOC; 0.9 s):

- First run: 193 findings. Reading them turned up false positives in 6 rules: comments caught on
  wrapped lines, `order&.` on an association, `content == true` on non-boolean values, a one-word
  `# FactoryBot` label, helpers that assert through other helpers, and exact-class assertions.
  All fixed, with regression specs.
- After the fixes: 163 findings. Of the 34 findings from the rules that fire least often (plus a
  sample of `Spec/StubsInternalCode`), every remaining one was a real issue or a deliberate opinion.
  Highlights:
  - `menuez_client_spec` examples like "includes tenant in X-Tenant header" assert nothing:
    `stub_request` without `.with(headers:)` passes whether or not the header is sent.
  - `AppMetadataHelper` turns any API failure into `{}`.
  - The 89 `Spec/StubsInternalCode` findings (mostly `ApiRequest`) are exactly what
    `admin/REVIEW.md` calls out as hiding silent-`nil` bugs.

`sandbox/` is a fresh Rails 8.1 app (SQLite, Solid Queue, RSpec, WebMock) for developing rules
against. Its expenses API was written by a coding agent from a plain feature brief, without knowing
about rubyslop. It came out clean (2 findings), which is a data point in itself: a clear brief
produced little slop. Messier agent sessions are the next thing to collect.

## Development

```sh
bundle exec rspec
exe/rubyslop .            # dogfood: must stay at 0 offenses
```
