# Template Adaptation Notes

`github-stats/` is adapted from
[`jstrieb/github-stats`](https://github.com/jstrieb/github-stats). Its upstream
Git history is retained. The current template baseline is upstream commit
`ef574fae2ce8311f3e1ebb43e07c0c0fae0a41b6`, which includes tag `2.0.1`
and the upstream fixes made after that release.

## Repository adaptation

- Moved `build.zig`, `build.zig.zon`, `src/`, and the module `.gitignore` into
  `github-stats/`.
- Replaced the upstream workflows with
  `.github/workflows/statistics.yml` for card generation and a separate
  `.github/workflows/pages.yml` for GitHub Pages deployment.
- Kept automatic `push` runs disabled. Card generation runs on a daily
  schedule or manual dispatch, and calls the Pages workflow after success.
- Scheduled card generation for 20:00 UTC every day and enabled manual
  dispatch.
- Added a GitHub-style root homepage and published it with
  `overview.svg` and `languages.svg` under `/cards/` on GitHub Pages.
- Replaced the upstream README with the Chrollis profile and removed
  `.gitattributes`.
- Kept the statistics application and SVG templates unchanged in this
  adaptation step.

## Card metadata

- Added the card generation time to the languages card footer as
  `Updated YYYY-MM-DD HH:MM UTC+N`.
- Added the UTC offset option, exposed as `--utc-offset-hours` and
  `UTC_OFFSET_HOURS`, with a default of `8` hours.
- Configured the statistics workflow to set `UTC_OFFSET_HOURS=8`.
- Increased the languages card height to fit its footer.
- Added an overview card footer with the included repository scope and the
  `github-stats` version.
- Increased the overview card height to 236 pixels so both cards match.

## Rejected access tokens

- Probe `https://api.github.com/user` before collecting statistics. HTTP 401
  is reported as `ACCESS_TOKEN rejected`, because GitHub does not distinguish
  an expired, revoked, or invalid token on that response.
- When a token is rejected, keep the previously generated languages card,
  rewrite only its token footer to `rejected`, and leave the previous
  overview card untouched.
- Show the token state in the languages card footer as `valid`,
  `unchecked`, or `rejected`.
- Restore both published SVGs from GitHub Pages before generation so they can
  be preserved when no new cards can be produced. The old `generated` branch is
  retained temporarily as a migration fallback.
- Emit a workflow warning when a card is kept with a rejected token.

## GitHub Pages deployment

- Keep deployment in `.github/workflows/pages.yml` as a reusable workflow
  instead of mixing Pages deployment into the statistics workflow.
- Publish the complete `_site/` directory, with the homepage at `/` and
  generated cards at `/cards/`.
- Allow a manual Pages run to reuse the currently published cards, so homepage
  changes do not require regenerating statistics.
- Serialize Pages deployments with a single `pages` concurrency group.

## Breaking configuration rename

- Renamed the public `timezone_offset` setting to `utc_offset_hours`.
- Renamed `--timezone-offset` to `--utc-offset-hours`.
- Renamed `TIMEZONE_OFFSET` to `UTC_OFFSET_HOURS`.

## Regression coverage

- Added tests for UTC offset formatting, including negative offsets and calendar
  rollovers.
- Added tests for rewriting rejected-token footers, idempotent updates, and
  missing footers.
- Added tests for the overview card scope and version footer.
- Added tests for template string substitution, number formatting, and unknown
  placeholders.
- Added `zig build test` to the statistics workflow.

## License

This repository remains distributed under GPLv3. See the repository's
`LICENSE` file for the full license text.
