# NOTE: Change Powershell default profile location
# https://stackoverflow.com/questions/61192049/powershell-profile-variable-pointing-to-wrong-location-where-is-profile-varia

# NOTE: remove default alias curlebRequest
# https://superuser.com/a/1755566
if (Test-Path -Path alias:curl)
{ 
	Remove-Item alias:curl 
}

# Check if module exists
# INFO: https://stackoverflow.com/questions/28740320/how-do-i-check-if-a-powershell-module-is-installed
# INFO: https://github.com/kelleyma49/PSFzf
if (Get-Module -ListAvailable -Name PSFzf)
{
	$env:FZF_DEFAULT_COMMAND="fd . --hidden --exclude .git"
	$env:FZF_CTRL_T_COMMAND="$env:FZF_DEFAULT_COMMAND"

	Import-Module PSFzf
	# https://github.com/kelleyma49/PSFzf/blob/master/docs/Set-PsFzfOption.md
	Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' -PSReadlineChordReverseHistory 'Ctrl+r' -GitKeyBindings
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
	# PowerShell drops a bare -- here; list a folder named -a with: ll '--' -a, or ll .\-a
	function Invoke-Eza
	{
		# Translate common PowerShell ls switches. After a quoted -- every argument is a path.
		for ($i = 0; $i -lt $args.Count; $i++)
		{
			if ($args[$i] -eq '--') { break }
			if ($args[$i] -eq '-Force') { $args[$i] = '--all' }
			if ($args[$i] -eq '-Recurse') { $args[$i] = '--recurse' }
		}
		eza --icons=auto @args
	}
	function Invoke-Eza-alF
	{
		eza -alF --icons=auto @args
	}
	# --git reads the status of the whole repository, so only llg and ltg use it.
	function Invoke-Eza-alF-git
	{
		eza -alF --git --icons=auto @args
	}
	function Invoke-Eza-aF
	{
		eza -aF --icons=auto @args
	}
	function Invoke-Eza-F
	{
		eza -F --icons=auto @args
	}
	function Invoke-Eza-tree
	{
		eza -alF --tree --level=2 --icons=auto @args
	}
	function Invoke-Eza-tree-git
	{
		eza -alF --tree --level=2 --git --icons=auto @args
	}
	# https://serverfault.com/a/452663
	Set-Alias -Name ls -Value Invoke-Eza -Option AllScope
	Set-Alias -Name ll -Value Invoke-Eza-alF
	Set-Alias -Name llg -Value Invoke-Eza-alF-git
	Set-Alias -Name la -Value Invoke-Eza-aF
	Set-Alias -Name l -Value Invoke-Eza-F
	Set-Alias -Name lt -Value Invoke-Eza-tree
	Set-Alias -Name ltg -Value Invoke-Eza-tree-git
}

if (Test-Command bat)
{
	Set-Alias -Name cat -Value bat -Option AllScope
}

Invoke-Expression (&starship init powershell)
fnm env --use-on-cd | Out-String | Invoke-Expression

# fnm starts in every folder with a package.json, but there only an "engines" field can change the version.
# "\u" may spell that name with escapes.
if ($env:FNM_VERSION_FILE_STRATEGY -eq 'local' -and (Test-Path function:Set-FnmOnLoad))
{
	$global:fnmOnLoad = ${function:Set-FnmOnLoad}
	function global:Set-FnmOnLoad
	{
		$skip = $false
		try
		{
			$skip = (Test-Path package.json) -and -not (Test-Path .nvmrc) -and -not (Test-Path .node-version) -and
				-not (Select-String -LiteralPath package.json -Pattern 'engines|\\u' -Quiet -ErrorAction Stop)
		} catch
		{
			# Leave a file that cannot be read to fnm.
		}
		if (-not $skip) { & $fnmOnLoad }
	}
}

# zoxide's own hook holds back the first prompt in a new folder until "zoxide add" ends.
# Its documented --hook none and --no-cmd leave room for a hook that does not wait.
$global:zoxidePath = (Get-Command zoxide -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Path
if ($zoxidePath -and $ExecutionContext.SessionState.LanguageMode -eq 'FullLanguage')
{
	Invoke-Expression (& { (zoxide init powershell --hook none --no-cmd | Out-String) })
	$global:zoxideLast = $PWD.ProviderPath

	# Two adds at once could lose one, and a query should find the folder just visited.
	function global:Wait-ZoxideAdd
	{
		# Give up on an add that hangs, so that it costs this wait only once.
		if ($zoxideAdd -and -not $zoxideAdd.WaitForExit(5000)) { $global:zoxideAdd = $null }
	}

	function global:Add-ZoxideFolder
	{
		if ($PWD.ProviderPath -eq $zoxideLast) { return }
		$global:zoxideLast = $PWD.ProviderPath
		if ($PWD.Provider.Name -ne 'FileSystem') { return }
		try
		{
			Wait-ZoxideAdd
			# Double a backslash at the end, as in "C:\", or it would escape the quote.
			$start = New-Object Diagnostics.ProcessStartInfo $zoxidePath, ('add -- "{0}"' -f ($zoxideLast -replace '\\+$', '$0$0'))
			$start.UseShellExecute = $false
			$start.CreateNoWindow = $true
			$global:zoxideAdd = [Diagnostics.Process]::Start($start)
		} catch
		{
			# A folder that is not recorded must not break the prompt.
		}
	}

	function global:z { Wait-ZoxideAdd; __zoxide_z @args }
	function global:zi { Wait-ZoxideAdd; __zoxide_zi @args }

	# Loading the profile again must not wrap this prompt in itself.
	if ("$function:prompt" -notlike '*Add-ZoxideFolder*')
	{
		$global:zoxidePrompt = $function:prompt
		function global:prompt
		{
			& $zoxidePrompt
			$null = Add-ZoxideFolder
		}
	}
} elseif ($zoxidePath)
{
	Invoke-Expression (& { (zoxide init powershell | Out-String) })
}
