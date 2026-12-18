# CLAUDE.md

Standalone PowerShell scripts that inventory every backup and restore point on a Veeam Backup & Replication (VBR) server, then analyse the export offline: Vault and storage sizing, repository migrations, finding where restore points live. Usage is in [README.md](README.md).

- `scripts/Get-VBRBackupInventory.ps1` is the **collector**. It runs on any Windows machine with the VBR console, usually in the console's PowerShell session, against a VBR server that may be remote (always remote for the Veeam Software Appliance). It is read-only and writes CSV files.
- `scripts/Compare-VBRBackupInventory.ps1` and `scripts/Measure-VBRSizingInput.ps1` run offline on those CSVs.

## Hard Rules

- **Check every change** with `pwsh -NoProfile -File tests/Test-ScriptRules.ps1` and `tests/Test-Collector.ps1` (the collector against a mock VBR; `-Scenario <name>` runs one scenario for a quick loop; `-KeepOutput` keeps its output and prints the folder). The rules check enforces pure ASCII, a clean parse, Get-only VBR cmdlets and a self-contained collector. CI runs both on PRs under Windows PowerShell 5.1 and PowerShell 7.
- **The collector describes the VBR server from the VBR session,** because it may run on another machine. Customers copy that one file over, or paste it in as a function, so shared state lives in a hashtable changed in place.
- **Customer and lab data stay out of everything published,** since the repo is public: files, commit messages, PR and issue text. That means collector output, customer, server, job and repository names, and figures from a real environment; describe a lab by its VBR build. Test fixtures come from a lab or are synthetic. The hooks in `.githooks` check commits (enable once per clone: `git config core.hooksPath .githooks`), and a Claude Code hook checks `gh issue` and `gh pr` text, body files included, before it is posted. Pass bodies as literal file paths. Text posted any other way (a browser, an API call) goes through `pwsh -NoProfile -File tools/Test-NoLabNames.ps1` first.
- **Columns are a contract:** add new CSV columns and keep existing ones, because the offline scripts read old CSVs too. A new output file also follows [docs/adding-an-output-file.md](docs/adding-an-output-file.md).

Review rules are in [CODING_STANDARDS.md](CODING_STANDARDS.md).

## Verified VBR Behaviour

Read [docs/vbr-sdk-notes.md](docs/vbr-sdk-notes.md) before changing matching or sizing logic. It records SDK behaviour verified on real servers, so build on it rather than re-deriving it.

## Working on the Scripts

- **There's no VBR server here (macOS).** Run the offline scripts with `pwsh` against lab CSVs. Collector changes are done only after a run on a lab VBR server; say which build.
- **To try a new SDK property,** add it to the `Probe_*.txt` dump, have it run in a lab, and build a column on it once you know what it returns. Adding or removing a probe section or sample follows [docs/probe-sections.md](docs/probe-sections.md).
- **Read every lab run, new or old, through the tools,** never by unzipping it: lab runs are zips in `lab-runs/` (gitignored). `pwsh -NoProfile -File tools/Read-ProbeRun.ps1` (the newest zip; `-Path <zip>` for another) says first when the run isn't from the working copy's collector, expands the zip, prints a masked summary and a probe section index, and gives the folder for follow-up reads. `tools/Test-ProbeRunJoins.ps1 -Path <zip>` checks every join, object storage matching included, and `tools/Compare-ProbeRun.ps1 -Before <zip> -After <zip>` diffs a rerun row by row; both mask names.
- **On macOS use `Sort-Object`;** `sort` is an alias only on Windows.
- **Pass array arguments with `pwsh -Command`** (`-BackupName a,b`); `pwsh -File` delivers them as one string.

## Commits

Use Conventional Commits (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`). Land changes on a branch through a pull request that is squash-merged into `main`.

## Agent skills

- **Issue tracker:** GitHub Issues. Read and write issues with the `gh` commands in `docs/agents/issue-tracker.md`, which also says how a ticket that prepares mock data is written.
- **Triage labels:** the defaults (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.
- **Build flow:** a multi-session build is a spec issue (`/to-spec`), split by `/to-tickets` into sub-issues, built with `/implement` or `/implement-spec`. Specs and plans live in issues, not files.
- **Domain docs:** single-context, `GLOSSARY.md` and `docs/adr/` at the root, created when first needed. See `docs/agents/domain.md`.
