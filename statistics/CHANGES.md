# Template Adaptation Notes

This repository was created from the GitHub Stats template. It is not a fork of the upstream repository.

## Changes made on 2026-11-07

- Remove original README.md and .gitattributes.
- Updated the GitHub Actions workflow to build the Zig application from the `statistics/` directory.
- Run the built application from the repository root so that `overview.svg` and `languages.svg` are generated there.
- Stage and push only the generated SVG files to the `generated` branch.
- Keep the existing README image URLs unchanged.
- No changes were made to the statistics application or SVG templates.
- Adjust the file name and the workflow name of workflow yaml.
- Change the cron from 00:04 to 20:00 everyday.

## Changes made on 2026-12-09

- Added a footer line to the languages card showing when the card was generated (`Updated YYYY-MM-DD HH:MM`), in a configurable timezone via `TIMEZONE_OFFSET` (defaults to `8`, UTC+8).
- Added an `ACCESS_TOKEN` status indicator to the same footer: `valid` when the token works, `expired` when GitHub rejects it.
- When the token has expired, the previously generated languages card is kept and only its footer is changed to `expired`, so the profile keeps showing old statistics instead of a broken card. The workflow emits a warning annotation in that case.
- Added a workflow step that restores the previous `overview.svg` and `languages.svg` from the `generated` branch before generating, to support the behaviour above.
- Added a matching footer to the overview card, so both cards are 236px tall: it shows the data scope (`public + private repos` by default, `public repos` when `EXCLUDE_PRIVATE` is set) and the `github-stats` version.

## License

This repository remains distributed under GPLv3. See the repository's LICENSE file for the full license text.
