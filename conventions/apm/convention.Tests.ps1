#requires -PSEdition Core
#requires -Version 7.0
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf8
[Console]::OutputEncoding = $utf8
$OutputEncoding = $utf8

# Define the Pester suite for the apm convention.
Describe 'apm convention' {
	BeforeAll {
		# Load the convention script and shared test helpers.
		$script:conventionScriptPath = Join-Path $PSScriptRoot 'convention.ps1'
		$script:testHelpersPath = Join-Path $PSScriptRoot '..' 'scripts' 'TestHelpers.ps1'
		. $script:testHelpersPath

		# Create a fake apm executable for the current platform.
		function script:NewFakeApmCommand {
			param(
				[Parameter(Mandatory = $true)]
				[string] $ToolDirectory,

				[Parameter(Mandatory = $true)]
				[string] $WindowsScript,

				[Parameter(Mandatory = $true)]
				[string] $BashScript
			)

			if ($IsWindows) {
				$commandPath = Join-Path $ToolDirectory 'apm.cmd'
				Set-Content -LiteralPath $commandPath -Value $WindowsScript -Encoding ascii
			}
			else {
				$commandPath = Join-Path $ToolDirectory 'apm'
				Set-Content -LiteralPath $commandPath -Value $BashScript
				& chmod +x $commandPath
				if ($LASTEXITCODE -ne 0) {
					throw 'Failed to mark fake apm script as executable.'
				}
			}
		}
	}

	It 'exits successfully without invoking apm when there is no apm.yml and no configured packages' {
		# Set up an empty repository and a fake apm invocation marker.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$apmInvocationPath = Join-Path $toolDirectory 'apm-invoked.txt'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH

		try {
			# Arrange the fake apm command on PATH without any convention inputs.
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
> "%APM_INVOCATION_PATH%" echo invoked
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf 'invoked\n' > "$APM_INVOCATION_PATH"
exit 0
'@
			$env:APM_INVOCATION_PATH = $apmInvocationPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and verify it leaves the repository untouched.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			Test-Path -LiteralPath $apmInvocationPath | Should -Be $false
			(Get-GitStatusLines -TestDirectory $testDirectory) | Should -BeNullOrEmpty
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_INVOCATION_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'runs apm install by default' {
		# Set up a repository with apm.yml and a fake argument capture file.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$argumentsPath = Join-Path $toolDirectory 'apm-arguments.txt'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH

		try {
			# Arrange a fake apm command that records its argument list.
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.yml'), "packages: []`ntargets:`n- copilot`n", $utf8)
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
> "%APM_ARGUMENTS_PATH%" echo %*
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$APM_ARGUMENTS_PATH"
exit 0
'@

			$env:APM_ARGUMENTS_PATH = $argumentsPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert it invokes apm with the default arguments.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			((Get-Content -LiteralPath $argumentsPath -Raw).TrimEnd("`r", "`n")) | Should -Be 'install --no-frozen'
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_ARGUMENTS_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'adds a copilot target to apm.yml when targets are missing' {
		# Set up a repository with an apm.yml that does not declare targets yet.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$argumentsPath = Join-Path $toolDirectory 'apm-arguments.txt'
		$manifestPath = Join-Path $testDirectory 'apm.yml'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH

		try {
			# Arrange a fake apm command that records its argument list.
			[System.IO.File]::WriteAllText($manifestPath, "packages: []`n", $utf8)
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
> "%APM_ARGUMENTS_PATH%" echo %*
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$APM_ARGUMENTS_PATH"
exit 0
'@

			$env:APM_ARGUMENTS_PATH = $argumentsPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention twice and assert it adds the targets declaration only once.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			(Get-Content -LiteralPath $manifestPath -Raw) | Should -Be "packages: []`ntargets:`n- copilot`n"
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			(Get-Content -LiteralPath $manifestPath -Raw) | Should -Be "packages: []`ntargets:`n- copilot`n"
			((Get-Content -LiteralPath $argumentsPath -Raw).TrimEnd("`r", "`n")) | Should -Be 'install --no-frozen'
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_ARGUMENTS_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'strips trailing blank lines before adding targets to apm.yml' {
		# Set up a repository with an apm.yml that ends with blank lines.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$manifestPath = Join-Path $testDirectory 'apm.yml'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH

		try {
			# Arrange a fake apm command and a manifest with trailing blank lines.
			[System.IO.File]::WriteAllText($manifestPath, "packages: []`n`n`n", $utf8)
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
exit 0
'@
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert no blank line is left before targets.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			(Get-Content -LiteralPath $manifestPath -Raw) | Should -Be "packages: []`ntargets:`n- copilot`n"
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'runs apm update --yes after install when the update setting is true' {
		# Set up a repository with apm.yml and an explicit update request.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$argumentsPath = Join-Path $toolDirectory 'apm-arguments.txt'
		$inputPath = New-ConventionInputFile -Settings @{
			update = $true
		}
		$originalPath = $env:PATH

		try {
			# Arrange a fake apm command that records its argument list.
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.yml'), "packages: []`ntargets:`n- copilot`n", $utf8)
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
>> "%APM_ARGUMENTS_PATH%" echo %*
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$APM_ARGUMENTS_PATH"
exit 0
'@

			$env:APM_ARGUMENTS_PATH = $argumentsPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert the update command is used after install.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			Get-Content -LiteralPath $argumentsPath | Should -Be @('install --no-frozen', 'update --yes')
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_ARGUMENTS_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'passes configured install packages to apm install' {
		# Set up convention input that includes configured apm packages.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$argumentsPath = Join-Path $toolDirectory 'apm-arguments.txt'
		$inputPath = New-ConventionInputFile -Settings @{
			install = @(
				'richlander/dotnet-inspect/skills/dotnet-inspect'
				'microsoft/playwright-cli/skills/playwright-cli'
			)
		}
		$originalPath = $env:PATH

		try {
			# Arrange a fake apm command that records package arguments.
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.yml'), "packages: []`ntargets:`n- copilot`n", $utf8)
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
> "%APM_ARGUMENTS_PATH%" echo %*
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$APM_ARGUMENTS_PATH"
exit 0
'@

			$env:APM_ARGUMENTS_PATH = $argumentsPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert configured packages are appended.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			((Get-Content -LiteralPath $argumentsPath -Raw).TrimEnd("`r", "`n")) | Should -Be 'install --no-frozen richlander/dotnet-inspect/skills/dotnet-inspect microsoft/playwright-cli/skills/playwright-cli'
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_ARGUMENTS_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'initializes apm.yml before installing configured packages and updating' {
		# Set up convention input that needs a new APM manifest before install and update.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$argumentsPath = Join-Path $toolDirectory 'apm-arguments.txt'
		$manifestPath = Join-Path $testDirectory 'apm.yml'
		$inputPath = New-ConventionInputFile -Settings @{
			install = @(
				'richlander/dotnet-inspect/skills/dotnet-inspect'
			)
			update = $true
		}
		$originalPath = $env:PATH

		try {
			# Arrange a fake apm command that creates the generated manifest during init.
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
>> "%APM_ARGUMENTS_PATH%" echo %*
if "%1"=="init" (
  > "%CD%\apm.yml" echo name: Generated
  >> "%CD%\apm.yml" echo author: Generated Person
  >> "%CD%\apm.yml" echo dependencies: {}
)
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$APM_ARGUMENTS_PATH"
if [ "$1" = "init" ]; then
cat > "$PWD/apm.yml" <<'EOF'
name: Generated
author: Generated Person
dependencies: {}
EOF
fi
exit 0
'@

			$env:APM_ARGUMENTS_PATH = $argumentsPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert it initializes, cleans, targets, installs, and updates in order.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			Get-Content -LiteralPath $argumentsPath | Should -Be @('init --yes', 'install --no-frozen richlander/dotnet-inspect/skills/dotnet-inspect', 'update --yes')
			(Get-Content -LiteralPath $manifestPath -Raw) | Should -Be "name: Generated`ndependencies: {}`ntargets:`n- copilot`n"
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_ARGUMENTS_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'removes deployed directories without per-file hashes before installing' {
		# Set up a repository whose lockfile mixes legacy unhashed directories with hashed files.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$argumentsPath = Join-Path $toolDirectory 'apm-arguments.txt'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH
		$legacySkillPath = Join-Path $testDirectory '.agents' 'skills' 'legacy'
		$hashedSkillPath = Join-Path $testDirectory '.agents' 'skills' 'hashed'
		$instructionPath = Join-Path $testDirectory '.github' 'instructions' 'sample.instructions.md'

		try {
			# Arrange deployed files and a lockfile in the formats written by older and newer apm versions.
			New-Item -ItemType Directory -Path $legacySkillPath, $hashedSkillPath, (Split-Path $instructionPath) -Force | Out-Null
			[System.IO.File]::WriteAllText((Join-Path $legacySkillPath 'SKILL.md'), "legacy`n", $utf8)
			[System.IO.File]::WriteAllText((Join-Path $hashedSkillPath 'SKILL.md'), "hashed`n", $utf8)
			[System.IO.File]::WriteAllText($instructionPath, "instructions`n", $utf8)
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.yml'), "packages: []`ntargets:`n- copilot`n", $utf8)
			$lockContent = @(
				"lockfile_version: '1'"
				'dependencies:'
				'- repo_url: example/legacy'
				'  deployed_files:'
				'  - .agents/skills/legacy'
				'  - .agents/skills/missing'
				'  content_hash: sha256:00'
				'- repo_url: example/hashed'
				'  deployed_files:'
				'  - .agents/skills/hashed'
				'  - .agents/skills/hashed/SKILL.md'
				'  - .github/instructions/sample.instructions.md'
				'  deployed_file_hashes:'
				'    .agents/skills/hashed/SKILL.md: sha256:01'
				'    .github/instructions/sample.instructions.md: sha256:02'
				'  content_hash: sha256:03'
			) -join "`n"
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.lock.yaml'), $lockContent + "`n", $utf8)
			Initialize-TestRepository -Path $testDirectory
			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
> "%APM_ARGUMENTS_PATH%" echo %*
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$APM_ARGUMENTS_PATH"
exit 0
'@

			$env:APM_ARGUMENTS_PATH = $argumentsPath
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert only the unhashed directory was removed before install.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			((Get-Content -LiteralPath $argumentsPath -Raw).TrimEnd("`r", "`n")) | Should -Be 'install --no-frozen'
			Test-Path -LiteralPath $legacySkillPath | Should -Be $false
			Test-Path -LiteralPath (Join-Path $hashedSkillPath 'SKILL.md') | Should -Be $true
			Test-Path -LiteralPath $instructionPath | Should -Be $true
		}
		finally {
			# Restore process state and remove temporary files.
			$env:PATH = $originalPath
			Remove-Item Env:APM_ARGUMENTS_PATH -ErrorAction SilentlyContinue
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'reverts apm.lock.yaml and removes .apm-local when the lock file is the only changed file' {
		# Set up a repository where apm can only update the lock file.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$lockFilePath = Join-Path $testDirectory 'apm.lock.yaml'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH
		$originalLockContent = "packages:`n  sample: 1.0.0`n"

		try {
			# Arrange committed apm files and a fake command that modifies the lock file and records a
			# self-ignoring checkout identity, as apm 0.37+ does.
			[System.IO.File]::WriteAllText($lockFilePath, $originalLockContent, $utf8)
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.yml'), "packages: []`ntargets:`n- copilot`n", $utf8)
			Initialize-TestRepository -Path $testDirectory

			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
>> "%CD%\apm.lock.yaml" echo updated: true
if not exist "%CD%\.apm-local" mkdir "%CD%\.apm-local"
> "%CD%\.apm-local\.gitignore" echo *
> "%CD%\.apm-local\installation" echo 0123456789abcdef0123456789abcdef
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf 'updated: true\n' >> "$PWD/apm.lock.yaml"
mkdir -p "$PWD/.apm-local"
printf '*\n' > "$PWD/.apm-local/.gitignore"
printf '0123456789abcdef0123456789abcdef\n' > "$PWD/.apm-local/installation"
exit 0
'@
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert the lock-only change is reverted along with the receipts bound to it.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			(Get-Content -LiteralPath $lockFilePath -Raw) | Should -Be $originalLockContent
			(Get-GitStatusLines -TestDirectory $testDirectory) | Should -BeNullOrEmpty
			Test-Path -LiteralPath (Join-Path $testDirectory '.apm-local') | Should -Be $false
		}
		finally {
			# Restore process state and remove temporary repositories.
			$env:PATH = $originalPath
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}

	It 'keeps apm.lock.yaml when apm also changes another file' {
		# Set up a repository where apm updates the lock file and package metadata.
		$testDirectory = New-TemporaryDirectory
		$toolDirectory = New-TemporaryDirectory
		$lockFilePath = Join-Path $testDirectory 'apm.lock.yaml'
		$packageFilePath = Join-Path $testDirectory 'package.json'
		$inputPath = New-ConventionInputFile -Settings @{}
		$originalPath = $env:PATH

		try {
			# Arrange committed files and a fake command that modifies both files.
			[System.IO.File]::WriteAllText($lockFilePath, "packages:`n  sample: 1.0.0`n", $utf8)
			[System.IO.File]::WriteAllText($packageFilePath, "{}`n", $utf8)
			[System.IO.File]::WriteAllText((Join-Path $testDirectory 'apm.yml'), "packages: []`ntargets:`n- copilot`n", $utf8)
			Initialize-TestRepository -Path $testDirectory

			NewFakeApmCommand -ToolDirectory $toolDirectory -WindowsScript @'
@echo off
setlocal
>> "%CD%\apm.lock.yaml" echo updated: true
>> "%CD%\package.json" echo // updated
if not exist "%CD%\.apm-local" mkdir "%CD%\.apm-local"
> "%CD%\.apm-local\.gitignore" echo *
> "%CD%\.apm-local\installation" echo 0123456789abcdef0123456789abcdef
exit /b 0
'@ -BashScript @'
#!/usr/bin/env bash
printf 'updated: true\n' >> "$PWD/apm.lock.yaml"
printf '// updated\n' >> "$PWD/package.json"
mkdir -p "$PWD/.apm-local"
printf '*\n' > "$PWD/.apm-local/.gitignore"
printf '0123456789abcdef0123456789abcdef\n' > "$PWD/.apm-local/installation"
exit 0
'@
			$env:PATH = $toolDirectory + [System.IO.Path]::PathSeparator + $originalPath

			# Run the convention and assert it preserves meaningful apm changes and the receipts bound to them.
			{ Invoke-ConventionScript -ScriptPath $conventionScriptPath -RepositoryRoot $testDirectory -InputPath $inputPath } | Should -Not -Throw
			(Get-Content -LiteralPath $lockFilePath -Raw) | Should -Match 'updated: true'
			Get-GitStatusLines -TestDirectory $testDirectory | Should -Be @(' M apm.lock.yaml', ' M package.json')
			Test-Path -LiteralPath (Join-Path $testDirectory '.apm-local' 'installation') | Should -Be $true
		}
		finally {
			# Restore process state and remove temporary repositories.
			$env:PATH = $originalPath
			Remove-Item -LiteralPath $inputPath -Force
			Remove-Item -LiteralPath $toolDirectory -Recurse -Force
			Remove-Item -LiteralPath $testDirectory -Recurse -Force
		}
	}
}
