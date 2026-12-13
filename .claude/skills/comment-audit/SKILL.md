---
name: comment-audit
description: Find the comments a reader could not work out from the code, and remove the rest. Use when asked to audit, trim or justify comments in Ruby code, or to check whether `# why:` comments earn their place.
---

# Comment audit

A comment earns its place when a capable reader, given the code and specs without it, would not
arrive at the fact it states. Reading a comment and asking "is this useful?" does not test that:
once you have read it, it looks obvious or looks valuable depending on mood. So the test is blind:
a fresh agent reads the code with every comment removed, and its account is compared with the
comments afterwards.

## Steps

1. List the comments under audit, each with the code line it sits on or above:
   `grep -rn "# why:" lib` (or the paths given). Record `path | next code line`, not line numbers,
   because numbers shift once comments are removed.
2. Make a comment-free copy in the scratchpad: copy `lib/`, `spec/` and `exe/` (not `README.md`,
   not `.git`, since both state the reasons outright), add a `.rubyslop.yml` that sets
   `Comments/Unmarked` `markers: []`, run `exe/rubyslop -r <copy> --fix --only Comments/Unmarked`,
   then delete that `.rubyslop.yml`. Check with grep that no comment text is left.
3. Start one fresh agent (a new agent, not a fork: a fork has already seen the comments). Give it
   only the copy and the anchor list. For each anchor ask for the non-obvious reason the code is
   written that way, the tempting change that would break it and how, and its confidence with the
   source (code, a named spec, general knowledge). Tell it to answer "nothing non-obvious" where
   that is true. Do not include the comments, a paraphrase of them, or a question that hints at
   the answer.
4. Compare each answer with its comment and give a verdict:
   - **Deduced**: the agent states the comment's fact, with medium or high confidence. The comment
     repeats what the code or a spec already says. Remove it.
   - **Missed**: the agent says nothing non-obvious, or gives a different reason. Keep the comment.
   - **Wrong**: the agent confidently proposes the change the comment warns against. Keep it; this
     is the strongest case for a comment.
   - **Partly**: the agent gets the mechanism but not the cause (for example it sees that Sentry
     hosts are exempt, not that a DSN key is public). Keep only the part it missed, and shorten.
5. Report a table of anchor, verdict and the agent's words, apply the removals and rewrites, then
   run `bundle exec rspec` and `exe/rubyslop .`.

## Reading the result

- One run is one sample. A comment the agent missed stays; a comment it deduced with low
  confidence stays too.
- A reason that lives only in a spec name counts as deduced, since the spec will still be there.
- A deduced comment sometimes points at code that should carry the fact itself: a better name or a
  constant removes the need for both the comment and the deduction.
