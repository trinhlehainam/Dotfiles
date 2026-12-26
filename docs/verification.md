# Sharing checks across worktrees and agents

Run focused checks from the checkout under review. For example, use `bun test ./scripts/worktree-dev.test.ts` for worktree tooling. With the plugins installed, use `make -C home/.shared-configs/nvim test-nvim SPEC=tests/plenary/spec/project_detection_spec.lua` for project detection. See [Neovim checks](../home/.shared-configs/nvim/tests/README.md) for the full suite.

When reviewers need the same full check, have one run it and share the commit, any local changes, tool versions, command, result and log location. Repeat it when those inputs change or an independent reproduction matters. Keep the full log local and share the relevant failure lines.

Run timing probes separately from full suites. On a host short of RAM, run the Neovim versions one at a time. If a provider rate-limits a review batch, keep the completed findings and resume only the unfinished scopes in smaller batches when capacity returns.
