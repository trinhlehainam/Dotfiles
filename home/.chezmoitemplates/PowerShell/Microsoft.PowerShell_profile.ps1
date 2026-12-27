# NOTE: Change Powershell default profile location
# https://stackoverflow.com/questions/61192049/powershell-profile-variable-pointing-to-wrong-location-where-is-profile-varia

# NOTE: remove default alias curlebRequest
# https://superuser.com/a/1755566
if (Test-Path -Path alias:curl)
{ 
	Remove-Item alias:curl 
}

# INFO: https://github.com/kelleyma49/PSFzf
# Finding the folder is much faster than Get-Module -ListAvailable.
if ($env:PSModulePath -split [IO.Path]::PathSeparator | Where-Object { $_ -and (Test-Path -LiteralPath "$_/PSFzf") })
{
	$env:FZF_DEFAULT_COMMAND="fd . --hidden --exclude .git"
	$env:FZF_CTRL_T_COMMAND="$env:FZF_DEFAULT_COMMAND"

	# Importing PSFzf takes seconds, so the first press of one of its keys does it.
	function Invoke-PsFzfKey
	{
		param (
			[string]$Chord,
			[scriptblock]$Handler
		)

		$options = @{
			PSReadlineChordProvider = 'Ctrl+t'
			PSReadlineChordReverseHistory = 'Ctrl+r'
		}
		if ($psFzfKeys.ContainsKey('Ctrl+g,Ctrl+b')) { $options.GitKeyBindings = $true }
		if ($psFzfKeys.ContainsKey('Alt+c')) { $options.PSReadlineChordSetLocation = 'Alt+c' }
		if ($psFzfKeys.ContainsKey('Alt+a')) { $options.PSReadlineChordReverseHistoryArgs = 'Alt+a' }

		$notice = ''
		if (-not [Console]::IsOutputRedirected -and -not (Get-Module PSFzf))
		{
			# Keep to the current row: wrapping could scroll the screen under PSReadLine.
			$left, $top = [Console]::CursorLeft, [Console]::CursorTop
			$room = [Math]::Max(0, [Console]::WindowWidth - $left - 1)
			$notice = ' [loading fzf...]'
			$notice = $notice.Substring(0, [Math]::Min($notice.Length, $room))
			[Console]::Write($notice)
		}
		$failure = $null
		try
		{
			Import-Module PSFzf -Global -ErrorAction Stop
			# Rebinds the keys below to PSFzf's own handlers.
			# https://github.com/kelleyma49/PSFzf/blob/master/docs/Set-PsFzfOption.md
			Set-PsFzfOption @options
		} catch
		{
			$failure = $_
		}
		if ($notice)
		{
			[Console]::SetCursorPosition($left, $top)
			[Console]::Write(' ' * $notice.Length)
			[Console]::SetCursorPosition($left, $top)
		}
		# Whatever PSFzf did not replace would repeat this slow setup on every press.
		$unset = @(Get-PSReadLineKeyHandler -Bound | Where-Object Description -eq 'Load PSFzf' | ForEach-Object Key)
		$unset | ForEach-Object { Remove-PSReadLineKeyHandler -Chord $_ }
		if ($unset -contains 'Ctrl+r') { Set-PSReadLineKeyHandler -Chord 'Ctrl+r' -Function ReverseSearchHistory }
		if (-not $failure -and $unset -contains $Chord) { $failure = "$Chord is not available" }
		if ($failure)
		{
			Write-Host "`nPSFzf: $failure"
			$encoding = [Console]::OutputEncoding
			[Console]::OutputEncoding = [Text.Encoding]::UTF8
			[Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt($null, [Console]::CursorTop)
			[Console]::OutputEncoding = $encoding
			return
		}
		# The handlers use functions private to the module, so run them in its scope.
		& (Get-Module PSFzf) $Handler
	}

	$psFzfKeys = @{
		'Ctrl+t' = { Invoke-PsFzfKey 'Ctrl+t' { Invoke-FzfPsReadlineHandlerProvider } }
		'Ctrl+r' = { Invoke-PsFzfKey 'Ctrl+r' { Invoke-FzfPsReadlineHandlerHistory } }
		'Alt+c' = { Invoke-PsFzfKey 'Alt+c' { Invoke-FzfPsReadlineHandlerSetLocation } }
		'Alt+a' = { Invoke-PsFzfKey 'Alt+a' { Invoke-FzfPsReadlineHandlerHistoryArgs } }
	}
	# PSFzf needs git.exe for these and leaves them unbound without it.
	if (Get-Command git.exe -ErrorAction SilentlyContinue)
	{
		$psFzfKeys += @{
			'Ctrl+g,Ctrl+b' = { Invoke-PsFzfKey 'Ctrl+g,Ctrl+b' { Update-CmdLine $(Invoke-PsFzfGitBranches) } }
			'Ctrl+g,Ctrl+f' = { Invoke-PsFzfKey 'Ctrl+g,Ctrl+f' { Update-CmdLine $(Invoke-PsFzfGitFiles) } }
			'Ctrl+g,Ctrl+h' = { Invoke-PsFzfKey 'Ctrl+g,Ctrl+h' { Update-CmdLine $(Invoke-PsFzfGitHashes) } }
			'Ctrl+g,Ctrl+p' = { Invoke-PsFzfKey 'Ctrl+g,Ctrl+p' { Update-CmdLine $(Invoke-PsFzfGitPullRequests) } }
			'Ctrl+g,Ctrl+s' = { Invoke-PsFzfKey 'Ctrl+g,Ctrl+s' { Update-CmdLine $(Invoke-PsFzfGitStashes) } }
			'Ctrl+g,Ctrl+t' = { Invoke-PsFzfKey 'Ctrl+g,Ctrl+t' { Update-CmdLine $(Invoke-PsFzfGitTags) } }
		}
	}
	if (Get-Command Set-PSReadLineKeyHandler -ErrorAction SilentlyContinue)
	{
		# Like PSFzf, leave its two default Alt keys alone when they are already bound.
		$boundKeys = (Get-PSReadLineKeyHandler -Bound | Where-Object Description -ne 'Load PSFzf').Key
		'Alt+c', 'Alt+a' | Where-Object { $boundKeys -contains $_ } | ForEach-Object { $psFzfKeys.Remove($_) }
		foreach ($chord in $psFzfKeys.Keys)
		{
			Set-PSReadLineKeyHandler -Chord $chord -Description 'Load PSFzf' -ScriptBlock $psFzfKeys[$chord]
		}
	}
} else
{
	Write-Host "PSFzf module does not exist"
}

# Add ~/bin to user path
$env:PATH += ";$env:USERPROFILE\bin"

function Get-CommandPath
{
	param (
		[string]$Command
	)

	$commandPath = (Get-Command $Command -ErrorAction SilentlyContinue).Path
	return $commandPath
}

function Test-Command
{
	param (
		[string]$Command
	)

	return $null -ne (Get-Command $Command -ErrorAction SilentlyContinue)
}

# https://yazi-rs.github.io/docs/installation/#windows
if (Test-Command yazi)
{
	$gitPath = Get-CommandPath "git"
	if ($null -ne $gitPath)
	{
		if ($gitPath.Contains("$env:PROGRAMFILES"))
		{
			$env:YAZI_FILE_ONE="$env:PROGRAMFILES\Git\usr\bin\file.exe"
		} elseif ($gitPath.Contains("$env:USERPROFILE\scoop"))
		{
			$env:YAZI_FILE_ONE="$env:USERPROFILE\scoop\apps\git\current\usr\bin\file.exe"
		}
	}

	# INFO: https://yazi-rs.github.io/docs/quick-start#shell-wrapper
	function y
	{
		$tmp = (New-TemporaryFile).FullName
		yazi.exe $args --cwd-file="$tmp"
		$cwd = Get-Content -Path $tmp -Encoding UTF8
		if (-not [String]::IsNullOrEmpty($cwd) -and $cwd -ne $PWD.Path)
		{
			Set-Location -LiteralPath (Resolve-Path -LiteralPath $cwd).Path
		}
		Remove-Item -Path $tmp
	}
}

Set-Alias which Get-Command
if (Test-Command nvim)
{
	[System.Environment]::SetEnvironmentVariable("EDITOR", "nvim")
	Set-Alias -Name v -Value nvim
	# Scripts preserve native exit status without binding the agents' command-line flags.
	Set-Alias -Name claude -Value (Join-Path $PSScriptRoot 'agent-prompt-editors/claude.ps1')
	Set-Alias -Name codex -Value (Join-Path $PSScriptRoot 'agent-prompt-editors/codex.ps1')
	Set-Alias -Name opencode -Value (Join-Path $PSScriptRoot 'agent-prompt-editors/opencode.ps1')
}

if (Test-Command pnpm)
{
	Set-Alias -Name pn -Value pnpm
}

if (Test-Command eza)
{
	function Invoke-Eza
	{
		eza --icons
	}
	function Invoke-Eza-alF
	{
		eza -alF --icons
	}
	function Invoke-Eza-aF
	{
		eza -aF --icons
	}
	function Invoke-Eza-F
	{
		eza -F --icons
	}
	function Invoke-Eza-tree
	{
		eza -alF --tree --level=2 --git --icons
	}
	# https://serverfault.com/a/452663
	Set-Alias -Name ls -Value Invoke-Eza -Option AllScope
	Set-Alias -Name ll -Value Invoke-Eza-alF
	Set-Alias -Name la -Value Invoke-Eza-aF
	Set-Alias -Name l -Value Invoke-Eza-F
	Set-Alias -Name lt -Value Invoke-Eza-tree
}

if (Test-Command bat)
{
	Set-Alias -Name cat -Value bat -Option AllScope
}

# Plain "starship init powershell" only prints a command that starts starship again with this flag.
Invoke-Expression (&starship init powershell --print-full-init | Out-String)
fnm env --use-on-cd | Out-String | Invoke-Expression
Invoke-Expression (& { (zoxide init powershell | Out-String) })
