# Nix cache in CI

Set the repository variables `ATTIC_URL` (the full URL ending in
`/cache`), `ATTIC_PUBLIC_KEY`, `ATTIC_TS_CLIENT_ID`, and `ATTIC_TS_AUDIENCE`.
Give publishers a repository-scoped `ATTIC_PUSH_TOKEN`.

The shared jobs join the tailnet with `tailscale/github-action` and configure
the existing Nix installer with the cache URL and trusted signing key. Jobs
with a publisher token use `ryanccn/attic-action` to push new store paths at
job cleanup. Its `skip-use` input keeps Nix on the independently configured
signing key. Jobs without the token can still read. An unset URL disables
cache integration.

Callers of `suite-baselines.yml` grant the job `contents: read` and
`id-token: write`. Forward the named publisher secret to enable uploads.
For standalone jobs, see [the checks workflow](../.github/workflows/ci.yml).
The Attic action reports upload failures as warnings. To verify publication,
check the post-job upload and fetch a newly published path from a clean store.

Outside-fork PRs can read when their runner joins the tailnet. If it cannot
join, they continue with normal Nix builds. Only same-repository runs publish.
