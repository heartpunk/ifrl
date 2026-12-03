# Fleet Nix cache in CI

IFRL configures the signed Attic substituter before the Nix consumers in
required CI, the Python and Lean baselines, the Actions audit, and the
BuildBuddy image workflow. Reusable workflows read the caller's repository
variables. Set `ATTIC_CI_ENABLED=true` and `ATTIC_PUBLIC_KEY` to enable the
cache with its independently verified signing key. Attic has priority 10.

Set `ATTIC_READ_URL` to the credential-free HTTPS endpoint for an Attic cache
containing only closures approved for distribution to PR runners. Limit the
endpoint to binary-cache GET and HEAD operations. This path is used by
reusable workflows, image jobs, and PR contexts without a Tailscale identity.
It needs no OIDC permission or repository secret.

The required CI workflow uses the private fleet endpoint
`http://abraxas.quetzal-celsius.ts.net:8080/fleet` on main pushes through
`ATTIC_TS_CLIENT_ID` and `ATTIC_TS_AUDIENCE`. Owner-authored same-repository
PRs can use a distinct `ATTIC_PR_TS_CLIENT_ID` and `ATTIC_PR_TS_AUDIENCE`.
Set the PR identity only after its issuer-side restrictions enforce the
repository, PR event, and trusted caller, including exclusion of fork PRs.
The workflow's event check is separate from that trust policy. Use the HTTPS
read path when the federation cannot enforce those restrictions.

Restrict `tag:github-attic-ci` to TCP port 8080 on Abraxas and check that no
other grant opens additional destinations or SSH to that tag. Leave the
existing trusted-main identity pinned to its main-branch subject. Keep
cache writes on IFRL pushes to main with the expiring, fleet-scoped
`ATTIC_PUSH_TOKEN`. The optional Cachix mirror runs after Attic publication.

Jobs that consume IFRL's shared Angr environment check the exact output in
Attic and restore its signed closure before building, with source and remote
builders disabled for that restore. Ordinary closure dependencies can come
from other configured substituters. Populate a new locked Angr closure in
Attic before running CI against a changed pin.
