<!-- BEGIN equilux-issue-linking (managed by install-local.sh; edit claude/CLAUDE.issues.md, not this block) -->
## Issues, commits and pull requests (all projects)

GitHub closes an issue when a commit or PR that names it with a closing keyword merges into the default branch.
Let that close issues; never close one by hand for work that is merging.

- Commits that fix an issue and will merge into the default branch end with `Closes #N` (or `Fixes` / `Resolves`).
  Commits that only touch an issue, or land on another branch first, use `Related to #N`.
- PRs into the default branch put `Closes #N` in the description; with no issue, `No issue: <reason>`.
  PRs into any other branch use `Related to #N`.
- One keyword per issue: `Closes #4, closes #5`, not `Closes #4, #5`.
- Before opening a PR, confirm it targets the default branch and its description and a commit carry `Closes #N`.
- A project's own AGENTS.md / CLAUDE.md rules take precedence over this block.

## Which repository an Issue goes in (all projects)

- File it where the files that must change to close it live.
- A problem in the playbook's workflows, templates, scripts or text goes in
  Equilux-Group-LLC/engineering-playbook, even if found while working elsewhere.
- Adopting or configuring the playbook in an app stays in that app's repository.
- If both need work, file two Issues. The app's links to the upstream one.
- The playbook is public: no private repo details, data or links to private
  content that the reader needs. Show the user the draft before filing there.
<!-- END equilux-issue-linking -->
