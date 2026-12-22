# QuotaPilot one-line installer for Windows (per-user, no administrator rights).
#
#   irm https://raw.githubusercontent.com/dwagwd/quotapilot/main/install.ps1 | iex
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/dwagwd/quotapilot/main/install.ps1))) -Uninstall
#
# Downloads QuotaPilot-Setup-x64.exe from the latest release at
# https://github.com/dwagwd/quotapilot/releases/download/<tag>/, checks its SHA-256 against the SHA256SUMS.txt of the same release
# (a mismatch runs nothing and installs nothing), then runs the installer silently, the way the app's own "Update now" does.
# -Uninstall runs the installer's uninstaller silently (it also removes QuotaPilot's settings and its changes to other tools).
#
# Tests only: QUOTAPILOT_INSTALL_TEST_BASE=<directory> makes the script read <base>\latest.json and <base>\download\<tag>\<asset>
# instead of GitHub. It is for CI; never set it yourself.

function Install-QuotaPilot {
    param([switch]$Uninstall)
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $repo = 'dwagwd/quotapilot'
    $apiUrl = "https://api.github.com/repos/$repo/releases/latest"
    $downloadBase = "https://github.com/$repo/releases/download"
    # When the API fails or is rate-limited, the Location header of this redirect names the latest tag.
    $redirectUrl = "https://github.com/$repo/releases/latest"
    $testBase = $env:QUOTAPILOT_INSTALL_TEST_BASE
    if ($testBase) {
        $apiUrl = Join-Path $testBase 'latest.json'
        $downloadBase = Join-Path $testBase 'download'
        $redirectUrl = Join-Path $testBase 'latest-redirect.txt'
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    # Must equal AppId in packaging/windows/quotapilot.iss (scripts/check-release.py compares them).
    $uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}_is1'

    if ($Uninstall) {
        if ($testBase) { throw 'quotapilot install: -Uninstall is not part of the test mode' }
        $entry = Get-ItemProperty -LiteralPath $uninstallKey -ErrorAction SilentlyContinue
        if (-not $entry -or -not $entry.UninstallString) {
            Write-Host 'Coderation is not installed with the installer (nothing to remove). With the zip, run: quotapilot uninstall'
            return
        }
        $uninstaller = [string]$entry.UninstallString
        $uninstaller = $uninstaller.Trim('"')
        if (-not (Test-Path -LiteralPath $uninstaller -PathType Leaf)) { throw "quotapilot install: the uninstaller was not found at $uninstaller" }
        Write-Host 'Removing Coderation...'
        $p = Start-Process -FilePath $uninstaller -ArgumentList @('/SILENT') -PassThru
        # Reading Handle keeps the process handle open, so ExitCode is reliable in Windows PowerShell 5.1 (not -Wait, see below).
        $null = $p.Handle
        $p.WaitForExit()
        if ($p.ExitCode -ne 0) { throw "quotapilot install: the uninstaller stopped with exit code $($p.ExitCode)" }
        Write-Host 'Coderation was removed.'
        return
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ('quotapilot-install-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $latestFile = Join-Path $work 'latest.json'
        $tag = ''
        try {
            if ($testBase) { Copy-Item -LiteralPath $apiUrl -Destination $latestFile -ErrorAction Stop } else { Invoke-WebRequest -UseBasicParsing -Uri $apiUrl -OutFile $latestFile -Headers @{ 'User-Agent' = 'quotapilot-install' } -ErrorAction Stop }
            $tag = [string](Get-Content -LiteralPath $latestFile -Raw | ConvertFrom-Json).tag_name
        } catch { $tag = '' }
        if (-not $tag) {
            # The API failed or is rate-limited: read the tag from the Location header of the releases/latest redirect, without loading the page.
            # After the repository was renamed the old address answers with the new address first and only then with the tag, so a few hops are
            # followed, but only between the two names of this repository on github.com.
            $hopUrl = $redirectUrl
            for ($hop = 1; $hop -le 4 -and -not $tag; $hop++) {
                $location = ''
                try {
                    if ($testBase) {
                        # Tests: latest-redirect.txt is the first answer, latest-redirect-2.txt the second, and so on.
                        if ($hop -gt 1) { $hopUrl = $redirectUrl -replace '\.txt$', "-$hop.txt" }
                        $location = (Get-Content -LiteralPath $hopUrl -Raw -ErrorAction Stop).Trim()
                    } else {
                        # HttpWebRequest, not Invoke-WebRequest: Windows PowerShell 5.1 and PowerShell 7 report an unfollowed redirect differently.
                        $request = [Net.HttpWebRequest][Net.WebRequest]::Create($hopUrl)
                        $request.Method = 'HEAD'
                        $request.AllowAutoRedirect = $false
                        $request.UserAgent = 'quotapilot-install'
                        $request.Timeout = 30000
                        $response = $request.GetResponse()
                        try { $location = [string]$response.Headers['Location'] } finally { $response.Close() }
                    }
                } catch { $location = '' }
                if ($location -cmatch '^https://github\.com/dwagwd/(quotapilot|coderation)/releases/tag/([^/?#]+)$') { $tag = $Matches[2] }
                elseif ($location -cmatch '^https://github\.com/dwagwd/(quotapilot|coderation)/releases/latest$') { $hopUrl = $location }
                else { break }
            }
            if (-not $tag) { throw 'quotapilot install: could not read the latest release information' }
        }
        # Only a plain release tag is accepted, so the download address can only be a QuotaPilot release asset.
        if ($tag -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') { throw "quotapilot install: unexpected release tag: $tag" }

        $asset = 'QuotaPilot-Setup-x64.exe'
        $sumsFile = Join-Path $work 'SHA256SUMS.txt'
        $setup = Join-Path $work $asset
        Write-Host "Downloading Coderation $tag ($asset)..."
        foreach ($pair in @(@('SHA256SUMS.txt', $sumsFile), @($asset, $setup))) {
            if ($testBase) { Copy-Item -LiteralPath (Join-Path (Join-Path $downloadBase $tag) $pair[0]) -Destination $pair[1] }
            else { Invoke-WebRequest -UseBasicParsing -Uri "$downloadBase/$tag/$($pair[0])" -OutFile $pair[1] -Headers @{ 'User-Agent' = 'quotapilot-install' } }
        }

        $expected = $null
        foreach ($line in Get-Content -LiteralPath $sumsFile) {
            if ($line -match '^([0-9A-Fa-f]{64})\s+\*?(.+?)\s*$' -and $Matches[2] -ceq $asset) { $expected = $Matches[1].ToLowerInvariant(); break }
        }
        if (-not $expected) { throw "quotapilot install: $asset is not listed in SHA256SUMS.txt; nothing was installed" }
        # .NET directly, not Get-FileHash: that cmdlet is missing when Windows PowerShell inherits a PowerShell 7 module path.
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $stream = [System.IO.File]::OpenRead($setup)
        try { $actual = (-join ($sha.ComputeHash($stream) | ForEach-Object { $_.ToString('x2') })) } finally { $stream.Dispose(); $sha.Dispose() }
        if ($actual -ne $expected) { throw "quotapilot install: checksum mismatch for $asset (expected $expected, got $actual); nothing was installed" }
        Write-Host 'Checksum verified.'

        # The same switches the app's "Update now" uses: shows progress, asks nothing, closes a running tray, starts QuotaPilot when done.
        $setupArgs = @('/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/RELAUNCH=1')
        $p = Start-Process -FilePath $setup -ArgumentList $setupArgs -PassThru
        $null = $p.Handle
        # WaitForExit, not -Wait: -Wait also waits for the tray that setup starts again, which never exits.
        $p.WaitForExit()
        if ($p.ExitCode -ne 0) { throw "quotapilot install: the installer stopped with exit code $($p.ExitCode)" }
        Write-Host "Coderation $tag is installed. Look for the Coderation icon in the tray; the command is: quotapilot status"
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# `irm ... | iex` passes nothing; a downloaded copy or a script block is called with -Uninstall.
Install-QuotaPilot -Uninstall:($args -contains '-Uninstall')
