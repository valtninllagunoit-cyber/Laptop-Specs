# GitHub settings for a sole owner — proposed, not applied

Create `Laptop-Specs` only after explicit publication approval: Public visibility, default branch `main`, no remote-generated README/license if importing the approved local source. Enable Issues and Discussions under Settings > General > Features. Public users can clone, fork, open issues and submit fork pull requests. Keep the owner as the only administrator and the only person with write/maintain access. Do not grant outside collaborators write access or authorize a release bot. Access controls govern the official repository; an approved MIT grant permits downstream forks and redistribution.

## Main branch without a self-approval deadlock

After the initial approved source has been pushed and `main` exists, open Settings > Rules > Rulesets > New branch ruleset. Name it `main-owner-workflow`, set Enforcement to Active and target the default branch or explicitly `main`.

| Rule | Setting |
| --- | --- |
| Require a pull request before merging | On |
| Required approving reviews | 0; leave Require approvals off if shown as a checkbox |
| Require code-owner approval | Off |
| Require approval of most recent push / another reviewer | Off |
| Require conversation resolution before merging | On |
| Block force pushes | On |
| Restrict deletions | On |
| Restrict updates | Off; sole-writer repository access provides owner-only merges |
| Required status checks | Add only after real CI checks exist and have been validated |
| Bypass actors | None needed for the normal owner PR workflow |

The owner reviews community contributions and performs every official merge. A mandatory independent approval is deliberately not configured: GitHub does not let authors approve their own PR. Requiring one approval or code-owner approval would deadlock a sole-owner repository without a bypass. With zero required approvals, the owner can merge their own PRs while community users still cannot merge because they lack write access. This policy relies on keeping the owner the sole writer; reassess rules before adding writers/apps.

CODEOWNERS is optional routing/documentation, not merge authorization. The included CODEOWNERS.example is inactive and has a placeholder. If desired, replace it with the real owner handle as .github/CODEOWNERS after review; keep required code-owner approval off for this sole-owner configuration. Required status checks can still block everyone if configured incorrectly; verify them before enforcement.

## Tags, releases and security

Only the owner should publish official tags and Releases. After a first approved release is planned, create a tag ruleset targeting `v*` that restricts creations to the repository administrator role using an always-allow bypass for that creation rule only. Separately protect matching tags against updates/deletions with no bypass. Do not apply the creation bypass to destructive protections. Verify available roles in the repository UI; organization teams are not assumed for personal repositories.

Settings > Actions > General: keep workflow token permissions read-only, require approval for outside fork workflows, and do not run untrusted PR code with write tokens or secrets. Never use pull_request_target to execute an untrusted checkout. No CI or release workflow is installed by this preparation. Enable available secret scanning/push protection and private vulnerability reporting; verify the Security tab offers private reporting. None of these replace source/history review.

Public repositories support rulesets on GitHub Free. UI wording/account capabilities can differ; inspect effective rules after saving. Administrators can change settings. Test with a non-writer contributor: fork PRs/issues work, direct push/merge/releases do not. Test an owner-authored PR to confirm it can merge without another approver, and verify force pushes/deletions are blocked. Keep an owner-controlled recovery method.

## Official references

- [Available rules and PR review options](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)
- [Create rulesets](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository)
- [CODEOWNERS](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners)
- [Protected branch review behavior](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches)
