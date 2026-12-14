# Private development and public source synchronization

Keep the private development repository and public repository independent. Never add the private repository as a public remote, merge/fetch its branches into the public repository, copy its .git, or push private refs/tags/stashes/reflogs. Do not synchronize directories wholesale. .gitignore does not remove already tracked data.

## Private improvements to public source

1. Develop and test privately. Record the exact source revision and any uncommitted changes; keep raw evidence private.
2. Identify suitable source/configuration/test changes against the approved public allowlist. Review new files individually. Exclude logs, reports, artifacts, caches, personal paths and release packages.
3. Export only explicitly approved files into a fresh staging directory with lengths and SHA-256 hashes. Preserve layout. Sanitize documentation separately; do not overwrite private engineering reports or repair historical evidence.
4. Review every exported file and metadata for secrets and identifying information. Validate links, imports and dependency/license changes. Record deliberate exclusions and do not silently drop required source.
5. Copy the reviewed files onto a feature branch of the public repository. Apply deletions only when explicitly approved. Never copy Git metadata. Run locked restores and relevant C#/PowerShell/Pester tests, using private ignored output directories and no live inspection by default.
6. Inspect the complete public Git diff and new/untracked files. Rescan the final source and proposed commit metadata. Review any accidental binary, private test fixture, workflow, dependency or hook changes.
7. Commit only the sanitized reviewed file set using the approved public identity; do not use git add . or git add -A. Keep provenance/change notes without private inspection identifiers.
8. Only after owner publication approval, push the public feature branch and merge through the official owner workflow. Keep executable releases behind separate packaging and physical gates.

Regenerate the publication manifest whenever source changes. Hash verification protects the selected bytes; it does not establish that their content is safe. Never use a private branch merge or --mirror/--all push as a synchronization shortcut.

## Community pull requests into private development

Review community PRs in a separate disposable public checkout without credentials or private evidence. Inspect code, dependencies, workflows, hooks, submodules, symlinks and binary files before executing tests. Do not execute untrusted code with elevated privileges or private environment secrets. Require clear provenance and preserve third-party notices.

After owner review and automated validation, merge in the public repository as appropriate. Export a reviewed diff or an explicit hashed file set from the approved public commit, inspect it again, and apply only those source changes on a new private development branch. Preserve public author/provenance attribution according to the applicable license. Review conflicts manually and rerun private regression tests; community approval is not physical hardware acceptance.

Record the public PR/commit reference in development notes without exporting private history. Future private-to-public transfers still use the allowlisted sanitized export process, never a merge of the private branch into public history.
