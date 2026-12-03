# Fleet Nix cache in CI

IFRL configures the signed Attic substituter before Nix runs in required
CI, Python and Lean baselines, the Actions audit, and the BuildBuddy image
workflow. Hosted jobs use the fixed IFRL release URL in the
`fleet-cache-read` action. That release serves an export of the locked IFRL
dependency paths from Abraxas Attic, with the original fleet signatures.
The hosted path needs no tailnet access, OIDC credential, or repository
variable for its URL. Other repositories can opt in with
`ATTIC_CI_ENABLED=true`, `ATTIC_PUBLIC_KEY`, and their own `ATTIC_READ_URL`.

Required CI on pushes to IFRL main reads directly from Abraxas over the
existing Tailscale workload identity. Keep this identity restricted to the
main-branch subject, and restrict its tag to TCP port 8080 on Abraxas.
Only pushes to main can publish to Attic with the fleet-scoped
`ATTIC_PUSH_TOKEN`. The optional Cachix mirror runs after Attic publication.

Jobs consuming IFRL's shared Angr environment require its exact locked
output in Attic or the hosted export and restore the closure with builders
disabled. Other configured substituters can supply ordinary dependencies.
When changing the locked Angr output, first populate Attic, then publish a
new release with the approved paths and their signed narinfo files. Keep
each original signature and use a flat NAR URL matching its release asset.
Update the fixed URL in the cache action in the same PR as the pin.
