# The first Tab can be inside a project with an invalid uv.toml.
if __dotfiles_completion=$(UV_NO_CONFIG=1 command uvx --generate-shell-completion bash); then
	eval "$__dotfiles_completion"
fi
# Return success even on failure so bash-completion can retry on the next Tab.
unset __dotfiles_completion
