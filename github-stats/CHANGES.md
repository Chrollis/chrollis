# Template Adaptation Notes

`github-stats/` is adapted from
[`jstrieb/github-stats`](https://github.com/jstrieb/github-stats). Its upstream
Git history is retained. The current template baseline is upstream commit
`ef574fae2ce8311f3e1ebb43e07c0c0fae0a41b6`, which includes release `2.0.1`
and the upstream fixes made after that release.

## Repository adaptation

- Moved `build.zig`, `build.zig.zon`, `src/`, and the module `.gitignore` into
  `github-stats/`.
- Replaced the upstream workflows with
  `.github/workflows/statistics.yml`.
- Renamed the workflow to `Update statistics cards`.
- Scheduled the workflow for 20:00 UTC every day and enabled manual dispatch.
- Published only `overview.svg` and `languages.svg` to the orphan `generated`
  branch so the profile README can display them.
- Replaced the upstream README with the Chrollis profile and removed
  `.gitattributes`.
- Kept the statistics application and SVG templates unchanged in this
  adaptation step.

## Card metadata

- Added the card generation time to the languages card footer as
  `Updated YYYY-MM-DD HH:MM UTC+N`.
- Added the `timezone_offset` option, exposed as `--timezone-offset` and
  `TIMEZONE_OFFSET`, with a default of `8` hours.
- Configured the statistics workflow to set `TIMEZONE_OFFSET=8`.
- Increased the languages card height to fit its footer.

## License

This repository remains distributed under GPLv3. See the repository's
`LICENSE` file for the full license text.
