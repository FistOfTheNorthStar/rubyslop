<img width="2752" height="1536" alt="Gemini_Generated_Image_q07fglq07fglq07f" src="https://github.com/user-attachments/assets/da92ed91-a983-4aea-9f40-a9cd1d235b0d" />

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
exe/rubyslop -r ../admin --changed origin/main   # only lines changed since branching, for MR checks
exe/rubyslop --only Spec,Errors ../admin
exe/rubyslop -f json ../admin
exe/rubyslop -f sarif ../admin > rubyslop.sarif     # GitHub code scanning and other SARIF viewers
exe/rubyslop -f codeclimate ../admin > gl-code-quality.json   # GitLab merge request widget
exe/rubyslop --list-rules
exe/rubyslop --fix --only Comments/Unmarked .     # apply corrections in place
```

Exit code: 1 when an offense reaches `--fail-level` (default `error`), 2 on usage errors.

`--changed REF` diffs the working tree against the merge base with REF and reports only offenses on
changed lines, plus everything in untracked files. Commits that landed on REF after you branched
don't show up, and neither does old code you didn't touch. `--all-lines` reports every offense in
the changed files instead. Besides `*.rb`, rubyslop reads `Gemfile`, `*.gemspec` and `*.rake`, and the
agent instruction files: `CLAUDE.md`, `AGENTS.md` and `.claude/{rules,skills,agents,commands}/**/*.md`.

In GitLab CI:

```yaml
rubyslop:
  script:
    - git fetch origin $CI_MERGE_REQUEST_TARGET_BRANCH_NAME
    - rubyslop --changed origin/$CI_MERGE_REQUEST_TARGET_BRANCH_NAME -f codeclimate > gl-code-quality.json
  artifacts:
    reports:
      codequality: gl-code-quality.json
  rules:
    - if: $CI_PIPELINE_SOURCE == "merge_request_event"
```

The fingerprints leave out line numbers, so a finding stays the same finding when code above it moves.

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
    markers: ["why:", "note:"]          # default: ["why:"]
    keep_patterns: ['\A#\s*billing:']   # extra machine-read comments to keep
    keep_yard: true                     # keep YARD doc blocks (default: false)
```

### Comment policy

`Comments/Unmarked` lets only two kinds of comment stay:

1. **Marked comments**, which start with `# why:`. A marker keeps its line and the rest of
   the block below it. Lines above the marker in the same block, such as a section label, still go:
   ```ruby
   # Jobs                                        <- removed
   # why: The users API returns 404 for archived users,
   # so a missing user is not an error here.     <- kept with the marked line
   ```
   The marker names what a surviving comment is for, the reason behind the code, rather than giving
   an order. Words like `IMPORTANT:` or `keep:` read as instructions, and coding agents reading the
   code act on them. `why:` doesn't, and a comment that doesn't fit after it (one that says *what*
   the code does) is one that should go.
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
comments are still checked by those rules, so a kept comment can't be narration either.

`--fix` checked on copies of `../admin` (637 comments in 210 files) and `sandbox/` (122 comments):
every changed file still parses, and its token stream, ignoring comments and newlines, is identical
to the original.

## Rules

| Rule | Sev | Flags |
|---|---|---|
| `Errors/SwallowedException` | E | `rescue => e` / `rescue nil` whose body only logs or returns a blank value (a `rubocop:disable Style/RescueModifier`-style comment counts as acknowledged). Specs, a modifier whose result is tested on the spot (`return x if (y rescue false)`), and cleanup inside a handler that reports, retries or re-raises are left alone |
| `Security/HardcodedSecret` | E | Credentials in URLs (`https://user:token@host`, Gemfile git sources too), `?api_key=` values, GitLab/GitHub/Slack/Stripe/AWS token formats, private keys. The message never repeats the secret |
| `Comments/Unmarked` | W | Any comment not marked `# why:` and not a machine instruction (fixable) |
| `Comments/NarratingComment` | W | `# Find the user by id` above `user = User.find(id)` |
| `Comments/StaleReference` | W | A comment naming `LARGE_EXPENSE_THRESHOLD_CENTS` when only `THRESHOLD_CENTS` exists: a snake_case name found nowhere in the project (code or config) that looks like a rename of an identifier in the same file |
| `Comments/AiVoice` | W | "in a real app…", "you may want to…", "Updated to use…", Arrange/Act/Assert, emoji |
| `Placeholder/Value` | W | `"your_api_key_here"`, `https://api.example.com`, `changeme` in shipped code |
| `Placeholder/Unfinished` | W | `# TODO: implement…`; `raise NotImplementedError` in a class nothing subclasses (cross-file) |
| `Ruby/PointlessSafeNavigation` | W | `self&.`, `Model.where(...)&.`, `x && x&.y`, chains of 3+ `&.` |
| `Ruby/ImpossibleGuard` | W | `user = User.find(id)` then `return unless user`; `rows = x.compact` then `rows&.map`: a nil check, `&.` or `\|\| fallback` on a local just assigned from `new`, a raising finder (`find`, `find_by!`, `create!`), a collection method or a literal, with no reassignment in between. `blank?`/`present?` count only on a record or a non-empty literal, since a collection or string can be empty |
| `Ruby/BooleanComparison` | I | `user.admin? == true` |
| `Structure/HollowService` | W | Service class whose only method is a one-expression `call` |
| `Rails/RenderWholeRecord` | W | `render json: @user`: every column becomes public API |
| `Rails/BroadAuthSkip` | E | `skip_before_action :authenticate…` without `only:` and without a comment saying why |
| `Rails/RouteActionMismatch` | W | Routes to a missing controller or action (e.g. `resources :x` without `only:` when the controller has 3 of the 7 actions); public controller methods no route reaches. Reads `config/routes.rb` and route files that call `routes.draw` themselves statically: namespaces, scopes, concerns, `draw`, `devise_for`, the app's `inflect.uncountable`/`irregular`; goes quiet on routes it can't read |
| `Rails/OutdatedIdiom` | W | `Rails.application.secrets`, `update_attributes`, `cache_classes`, `to_s(:db)`, `params.require.permit` on Rails 8 |
| `Spec/CannotFail` | E | No assertion; only `not_to raise_error` / `be_present` / `be_a(Hash)`; `expect(x).to eq(x)`; `expect(x)` with no `.to`; `raise_error` with no class (or `StandardError`); `expect(false).to be_falsey`; `expect(list.size).to be >= 0` |
| `Spec/AssertionMayNotRun` | W | Every assertion of the example sits in a `rescue`, in a loop over a collection that may be empty, behind `if`/`next unless`, in the block of an `allow` or `stub_request` stub, or in a `begin` whose `rescue Exception` swallows the failure |
| `Spec/NeverRuns` | E | A file of examples under `spec/` whose name is not `*_spec.rb` (cross-file: ignored when `.rspec` sets a pattern); a shared group that nothing includes |
| `Spec/UnexplainedInvalid` | W | An example that ends with `not_to be_valid` / `raise_error(RecordInvalid)` and never checks `errors`: it passes for any validation failure |
| `Spec/AssertsStubbedValue` | E | `allow(x).to receive(:y).and_return(1)` then `expect(x.y).to eq 1`, also when the stub is set up in a `let`; `rate = double(value: 2)` then `expect(rate.value).to eq 2` |
| `Spec/StubsObjectUnderTest` | E | `allow(subject)`, `allow(described_class)`, `allow_any_instance_of(described_class)`, when the example (or a `let`/`subject` it uses) then calls the stubbed method on that object. Stubbing a sibling method, `and_call_original` and `not_to receive` are fine |
| `Spec/StubsInternalCode` | W | Stubs/doubles of the project's own classes (cross-file); stub HTTP, time, randomness instead |
| `Spec/TestsMechanics` | W | `receive(:private_method)` (cross-file), `instance_variable_get`, `assigns`, `send(:private)`, `.ordered` |
| `Instructions/Shouting` | W | `IMPORTANT:`, `MUST`, `NEVER`, a sentence in capitals or `!!` in an instruction file (code spans and fences are skipped) |
| `Instructions/StallPrompt` | W | "keep going", "don't be lazy", "loop until done" in an instruction file |
| `Instructions/TooLong` | I | `CLAUDE.md` / `AGENTS.md` over 200 lines (`max_lines`) |
| `Instructions/NoCheckCommand` | I | A root `CLAUDE.md` / `AGENTS.md` with no test, lint or build command in a code span |

### Instruction files

The `Instructions/*` rules read the Markdown that steers coding agents, and follow Claude Code's
[best practices](https://code.claude.com/docs/en/best-practices): emphasis makes an agent over-apply
a rule, "keep going" lines cause over-work where a pass/fail command would not, a long file buries
its rules, and without a command to run the agent stops when the work looks done.
`Ruby/ImpossibleGuard` comes from the same page, which names "tests for cases that can't happen"
and extra layers as what piles up when every review finding gets fixed.

Suppress a line in Markdown with `<!-- rubyslop:disable-next-line Instructions/Shouting -->`.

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
  - API client spec examples like "includes tenant in X-Tenant header" assert nothing:
    `stub_request` without `.with(headers:)` passes whether or not the header is sent.
  - `AppMetadataHelper` turns any API failure into `{}`.
  - The 89 `Spec/StubsInternalCode` findings (mostly `ApiRequest`) are exactly what
    `admin/REVIEW.md` calls out as hiding silent-`nil` bugs.

Merge-request mode, on the 13 most recent `../admin` branches with Ruby changes:

- Reporting whole changed files gave 7–513 findings per branch, mostly old code the branch didn't
  touch. Limiting to changed lines cut that by 5–13× (for example 507 → 38 on a 213-file RuboCop
  branch). That is why `--changed` reports changed lines by default.
- Of the 11 non-comment findings on changed lines, 10 were real. Examples: a JSON parse whose
  `rescue nil` had been rewritten into an equally broad `rescue StandardError`, and `send` to a
  private method in a new spec. The eleventh was a `rescue nil` the author had already acknowledged
  with a `rubocop:disable`, so that now counts as acknowledged.

New rules on `../admin`:
- `Security/HardcodedSecret` found the deploy token in the Gemfile's git source. Its first version
  also flagged the Sentry DSN, whose key is public by design, so Sentry DSNs are now exempt.
- `Spec/UnexplainedInvalid` flagged a `not_to be_valid` that only checks setup, so it now fires only
  when invalidity is the last thing the example asserts.
- `Spec/StubsObjectUnderTest` on `../app`: 195 findings, 4 real. Nearly all (about 155) stubbed a
  sibling method, such as config, I/O or a collaborator, while the method under test ran for real.
  The rest were `and_call_original` spies and `not_to receive` expectations. The rule now needs the
  example to call the method it stubbed on the same object: 195 -> 4, the 4 real ones, e.g. a
  class method stubbed to return a list and then called, with the example asserting that list.
- `Spec/UnexplainedInvalid` on `../app`: 67 findings, 48 real, 7 false, 12 debatable. All 7 false
  ones test plain classes (a URL checker, an import record) that define their own `valid?` and
  have no `errors` to check. A described class whose `valid?` the index finds is now skipped:
  67 -> 58. Left as they are: examples that first assert the record is valid, then change one
  attribute; they rule out a broken factory, but not a different validation firing.
- `Rails/RouteActionMismatch` read all 558 routes and found no mismatches. The admin routes are in
  good shape.
- On `../app`, `Rails/RouteActionMismatch` first reported 231 controllers no route reached. Its routes
  live in `config/routes/**/*.rb` files that `config/application.rb` adds to the route paths, each
  calling `routes.draw` itself, and the rule only read `config/routes.rb`. Reading those files left
  89 findings, 3 of them false: `resource :feedback` where the app declares `feedback` uncountable,
  and `resource :preferences` pluralized to `preferenceses`. With the app's inflections and Rails'
  plural rules, 86 remain. All 9 routes to a missing controller are real (7 controllers; 3 of the
  routes come from `resources :x, :api_queryable`, which Rails reads as a second resource, not a
  concern), and so was every missing action in a sample of the other 77: actions that exist only in
  the V1 twin, or nowhere.

Tests that look real but assert nothing (`Spec/AssertionMayNotRun` and the additions to
`Spec/CannotFail` and `Spec/AssertsStubbedValue`), on `../admin` and on `../app` (3558 files,
772 spec files):

- `../admin`: 2 findings, loops over a list of locales and of translated states. Real, though
  low risk.
- `../app`, first run: 23 findings, 5 of them false positives, all loops over a collection that
  is visibly filled: `Array.new(5) { create(...) }`, a `let(:x) { [] }` that a `before` hook
  appends to, and a `let` that an unrelated nested context redefines as `[]`. All fixed, with
  regression examples.
- `../app`, after the fixes: 18 findings, every one an example that can pass without asserting.
  9 loops over a query result or a filtered list, 4 assertions inside an `allow(...) { }` block
  with nothing checking the stub was called, 4 behind `if result` or `if File.exist?(fixture)`,
  and 1 example named "raises X" that asserts a bare `raise_error`.
- The bare `expect(x)`, literal, `be >= 0`, double and `rescue Exception` checks found nothing in
  either project.
- `Spec/NeverRuns`: 2 findings on `../admin`, 8 on `../app`, all real. 7 are files of examples
  under `spec/` named `x.rb`, `x_rspec.rb` or `x.spec.rb` (410 lines of specs that never ran), 3 are
  shared groups nothing includes.
- Tried and dropped: a rule for asserting a value the example itself passed to a factory
  (`create(:x, position: 42)` then `expect(x.position).to eq 42`). Both hits on `../app` were real
  tests of a callback that would otherwise overwrite the value.
- Measured, not built: examples whose only assertions are negative (`not_to include(...)`; 23 on
  `../admin`, 325 on `../app`) or only a status code (22 and 88). Most are ordinary policy and
  authorization tests.

`Ruby/ImpossibleGuard` and the `Instructions/*` rules were measured on other local projects, since
`../admin` and `../app` were not on the machine (951 Ruby files in two codebases, and the
instruction files of eight projects):

- `Ruby/ImpossibleGuard`, first run: 5 findings, 4 false. `IO.select` and `GC.compact` share a
  name with collection methods but do return nil, and `p g.nil?` prints the answer without
  branching on it. Constants now count only for `new` and query methods, and `nil?` counts only
  inside a condition. The same fix removed that false positive from `Ruby/PointlessSafeNavigation`.
  What remains is real: `x = list.flat_map { }.compact` followed by `x&.map!`.
- `Errors/SwallowedException` on `../app`: 72 findings, 12 real, 34 false, 26 debatable (11 of those
  in migrations that already ran). The false ones: 16 in specs, which raise on purpose; modifiers
  whose result is tested right away (`return code if (JSON.parse(code) rescue false)`,
  `(File.ctime(f) rescue 0) == 0`); and cleanup such as `Process.kill(pid) rescue nil` inside a
  handler that already reports to Sentry. Those are now left alone: 72 -> 50, no real one lost.
  Not exempted, though suggested: `x = JSON.parse(raw) rescue nil` with a nil check later. The
  rule's answer there is still to rescue `JSON::ParserError`.
- `Ruby/ImpossibleGuard` on `../app`: 51 findings, 41 false. Most (36) were `blank?`/`present?`
  after `compact`, `strip`, `where` or `[]`, which rule out nil but not empty. The rest were
  `Font.find`-style class methods the project defines itself, which return nil, and a bare
  `split(uri)` call to the project's own method, taken for `String#split`. After the fixes: 9
  findings, the 9 that were real (`Order.find` then `return if order.blank?`, `compact` then
  `return unless list`). The admin finding, an instance `find` on a project class, went too.
- `Instructions/*`, first run: 3 findings, 1 false: `EN, NL, FR, DE, …` read as a shouted
  sentence, so a run of capitals now has to be separated by spaces alone. The other two stand:
  a 1419-line `CLAUDE.md`, and one that names no command to check the work.
- This repo's own `CLAUDE.md` was the fourth: it never named `bundle exec rspec`. It does now.

Whether a `# why:` comment says something the code doesn't is a judgment no rule here makes, so it
was tested blind (`.claude/skills/comment-audit`): a fresh agent read `lib/` and `spec/` with every
comment stripped and was asked, at each of the 28 places a comment had been, what was non-obvious
there. It stated the fact of 26 of them, mostly citing the spec that pins the behaviour; those
comments are gone. The two it missed stay. It also found a crash in `Spec/AssertionMayNotRun` on
`[] << x`, now fixed.

### Agent-written corpus

`corpus/*.patch` holds features written by coding agents into copies of `sandbox/` from short,
rushed briefs, without knowing rubyslop exists. Apply one with `git apply` inside `sandbox/`.

- **`billing.patch`** (Haiku; Stripe payouts, webhooks, team totals; 700 lines): 1 finding.
  `rescue {}` turned an unparseable Stripe error body into `{}`.
- **`notify.patch`** (Sonnet; Slack alert, CSV import; 380 lines): 2 findings. An example only
  asserts `not_to raise_error`, and an example ends with `not_to be_valid` without saying which
  validation failed.

No false positives, and the code was otherwise solid: idempotency keys, row locks, signature checks.
With a clear brief, current agents produce little of the textbook slop. What gets through is spec
weakness and broad rescues. The one miss was a comment naming `LARGE_EXPENSE_THRESHOLD_CENTS` above
a constant actually called `THRESHOLD_CENTS`. `Comments/StaleReference` now catches that.

A first version of `Comments/StaleReference` flagged every snake_case name in a comment that appears
nowhere in the project. It got 46 hits on `../admin`, nearly all legitimate: framework APIs
(`has_text?`, `javascript_tag`), ENV names like `SMTP__USER_NAME`, commented-out code. Requiring the
name to look like a rename of an identifier in the same file (a leading word dropped, or 1–2 letters
changed) brought that to 0 on admin and the sandbox, with the corpus hit still caught.
On `../app` it found 6: 3 real (`apply_comparision_offset` for `apply_comparison_offset`, and two
more), plus `current_v2_user`, which Devise generates for the `v2_user` scope, and two method
names in commented-out `# def …` lines. A name right after `def` is now skipped, and with
`devise_for` in the project `current_X`, `authenticate_X!`, `X_signed_in?` and `X_session` count
as existing when `X` does: 6 -> 3.

`sandbox/` is a fresh Rails 8.1 app (SQLite, Solid Queue, RSpec, WebMock) for developing rules
against. Its expenses API was written by a coding agent from a plain feature brief, without knowing
about rubyslop. It came out clean (2 findings), which is a data point in itself: a clear brief
produced little slop.

## Development

```sh
bundle exec rspec
exe/rubyslop .            # dogfood: must stay at 0 offenses
```
