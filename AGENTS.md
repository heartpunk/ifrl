# Suite dependency rule

**All references between suite repositories use `main`. Only native lockfiles pin revisions.**

Merge IFRL changes first. Once they are on IFRL `main`, update consumers.
Use `@main` for shared workflows and actions, `baseline-ref: main` for IFRL,
and `main` for source dependencies. Never point a consumer at a PR head,
feature branch, tag, or literal commit. Refresh lockfiles regularly from
merged `main` with the package manager and review the resulting diff.
