# Caliber plugin (placeholder)

Shows Caliber's view of the project (`PR_PROJECT`): progress, acceptance-criteria (AC) completion, status, links to the
PRD and technical docs, and reviews.

**Status: not finished.** The Caliber CLI was not on this Mac, there are no hosts registered for `rig host list`, and
the host list the app keeps is in its keychain, so `command -v caliber` could not be checked on the person's hosts.
`caliber.mjs` runs a guessed `caliber status` and prints it as-is. It will not break, but it does not yet show AC
completion, docs or reviews.

## Questions for the person

1. Which host(s) have `caliber`, and what does `caliber --help` print there?
2. Which commands give: overall progress, AC completion (per AC, done or not), status, the PRD and technical docs
   (paths, or URLs), and the reviews (list, verdict)?
3. Does any command print JSON (`--json`)? JSON lets the tab show checkboxes and links instead of raw text.
4. Where do the PRD, technical docs and reviews live: files in the project (then the tab links their paths), or only
   behind the CLI?
5. Is it run per project directory (`PR_PROJECT`), or does it need a name or id?

## Finish it

Put the confirmed commands into `COMMANDS` in `caliber.mjs`, or render JSON as a Markdown task list (`- [x] AC-1 …`).
Test with `PR_PROJECT=/path/to/project node caliber.mjs`.
