# PowerShell project guide

This repository collects standalone administrative scripts and worked examples. Use the task index in README.md for prerequisites and examples. Keep private working notes and diagnostic output outside the checkout.

## Code and safety

- Write in British English. Aim for Windows PowerShell 5.1 and PowerShell 7. Keep .ps1 files ASCII or use a UTF-8 BOM when they contain non-ASCII text.
- Use an approved Verb-Noun name, comment-based help, script-level parameters and structured output. Keep examples that should be run individually in Markdown.
- Validate input, handle native program failures, use literal paths and support -WhatIf for changes. Avoid automatic installs, account changes, embedded credentials and silent overwrites.
- Only use synthetic data for testing. Never run collections of scripts, load tests, diagnostic exports or commands against a real directory, cloud account or customer server during review.

## Automatic branching and merge approval

Verify the Git root, status, default branch, local and remote-tracking refs and worktrees before editing. Use a separate short-lived branch and linked worktree per independent change. Continue related work on that branch. Preserve other changes. Never develop directly on the default branch.

Run offline checks outside this repository with temporary fixtures and review the complete diff against the current base. Stage individual files and check for sensitive information. Report the branch, results and gaps. Ask Nathan before merging each branch into main and wait for explicit approval. Recheck both tips and working copies first. Publication and deployment require separate permission.

## Local checks

Use `pwsh -NoProfile` and parse scripts with `System.Management.Automation.Language.Parser.ParseFile`. With PSScriptAnalyzer available, run `Invoke-ScriptAnalyzer -Path . -Recurse`. Keep lab scripts, tests and fixtures outside this repository. There is no build or deployment step.
