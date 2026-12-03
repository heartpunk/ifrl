# Fleet Nix cache in CI

Trusted pushes to `main` can use the signed Attic cache at
`http://abraxas.quetzal-celsius.ts.net:8080/fleet`. Pull request jobs and
reusable baselines use the existing public Cachix caches. The fleet setup
provides Nix with an independently obtained public signing key and a
substituter priority of 10. Nix continues to require signatures.

Enable each repository after the following prerequisites are in place:

1. Confirm the existing Abraxas service supports unauthenticated binary-cache
   reads over the tailnet and serves the expected signing key. Verify the key
   through the operator's trusted deployment configuration.
2. Configure a distinct Tailscale workload identity per repository, issued by
   `https://token.actions.githubusercontent.com`. Match the exact audience
   and subject `repo:heartpunk/<repo>:ref:refs/heads/main`. Keep alternate
   subjects for pull requests, other branches and tags out of this trust. Give
   `tag:github-attic-ci` access only to TCP port 8080 on the Abraxas cache
   host. Check that no existing grant opens additional destinations or SSH to
   that tag. The CI job requests an ephemeral node via OIDC.
3. Set repository variables `ATTIC_TS_CLIENT_ID`, `ATTIC_TS_AUDIENCE`, and
   `ATTIC_PUBLIC_KEY`. Set the repository secret `ATTIC_PUSH_TOKEN` using
   its own expiring token limited to pushing to `fleet`. Follow GitHub's
   default fork policy of withholding secrets and write permissions from
   fork pull requests. Keep Tailscale's exact repository/branch restriction
   independent of GitHub's pull request approval setting.
4. Enable `ATTIC_CI_ENABLED=true` and run CI from a trusted push to
   `main`. Existing `CACHIX_AUTH_TOKEN` is optional. Until the opt-in,
   the migrated workflows build and use public substituters. They begin
   publishing when Attic is enabled.

Publish only the explicit profile roots collected during the checks. The
publisher resolves each profile symlink to its exact Nix store path. Attic
receives those roots first and computes the closure. If Attic fails, the
job fails. Cachix receives the same roots after primary success, and an
absent token or a failed mirror produces a warning.

For the first live rollout, record an exact path published on the main
runner. On a fresh **authorized** runner, configure the same signed
substituters and restore the path with builds disabled. Confirm the logs show
an Attic substitution. Compare it with a fleet machine evaluating the same
locked inputs, target and platform. To test fallback, repeat with Attic
omitted and a known public Cachix path. Disable the repository variable if
the fleet cache needs to be taken out of rotation.
