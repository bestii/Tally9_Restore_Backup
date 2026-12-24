$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent $PSScriptRoot
$script:EntryPoint = Join-Path $script:RepoRoot 'scripts\TallySync.ps1'
$script:PowerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not [System.IO.File]::Exists($script:PowerShellExe)) { $script:PowerShellExe = 'powershell.exe' }

$script:Results = New-Object System.Collections.ArrayList
$script:TotalFailures = 0
$script:CurrentTestFailures = 0
$script:CurrentTestName = ''
$script:CurrentWorkspace = $null
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Start-Test {
    param([string]$Name)
    $script:CurrentTestName = $Name
    $script:CurrentTestFailures = 0
}

function Add-Failure {
    param([string]$Message)
    $script:CurrentTestFailures = $script:CurrentTestFailures + 1
    $script:TotalFailures = $script:TotalFailures + 1
    Write-Host ('  FAIL: ' + $Message)
}

function Complete-Test {
    $passed = ($script:CurrentTestFailures -eq 0)
    if ($passed) { $status = 'PASS' } else { $status = 'FAIL' }
    Write-Host ('[' + $status + '] ' + $script:CurrentTestName)
    [void]$script:Results.Add([pscustomobject]@{
        Name = $script:CurrentTestName
        Passed = $passed
        Failures = $script:CurrentTestFailures
    })
}

function Run-Test {
    param([string]$Name, [scriptblock]$Body)
    Start-Test -Name $Name
    try {
        & $Body
    } catch {
        Add-Failure ('Unexpected test exception: ' + $_.Exception.Message)
    } finally {
        if ($null -ne $script:CurrentWorkspace) {
            $root = [string]$script:CurrentWorkspace.Root
            if ([System.IO.Directory]::Exists($root)) {
                try { [System.IO.Directory]::Delete($root, $true) } catch { }
            }
            $script:CurrentWorkspace = $null
        }
    }
    Complete-Test
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Label)
    if ($null -eq $Expected) {
        if ($null -ne $Actual) { Add-Failure ($Label + ' expected <null> but got <' + [string]$Actual + '>') }
        return
    }
    if ($null -eq $Actual) {
        Add-Failure ($Label + ' expected <' + [string]$Expected + '> but got <null>')
        return
    }
    if (-not [object]::Equals($Expected, $Actual)) {
        Add-Failure ($Label + ' expected <' + [string]$Expected + '> but got <' + [string]$Actual + '>')
    }
}

function Assert-True {
    param($Condition, [string]$Label)
    if (-not $Condition) { Add-Failure ($Label + ' [expected true]') }
}

function Assert-False {
    param($Condition, [string]$Label)
    if ($Condition) { Add-Failure ($Label + ' [expected false]') }
}

function Assert-Match {
    param([string]$Text, [string]$Pattern, [string]$Label)
    if ($Text -cnotmatch $Pattern) {
        Add-Failure ($Label + ' text <' + $Text + '> did not match <' + $Pattern + '>')
    }
}

function Assert-Contains {
    param([string]$Text, [string]$Needle, [string]$Label)
    if (-not $Text.Contains($Needle)) {
        Add-Failure ($Label + ' text did not contain <' + $Needle + '>; actual: <' + $Text + '>')
    }
}

function Get-Sha256Bytes {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hashBytes = $sha.ComputeHash($Bytes) } finally { $sha.Dispose() }
    return ([System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant())
}

function Get-FileSha256 {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    return (Get-Sha256Bytes -Bytes $bytes)
}

function Write-TextFile {
    param([string]$Path, [string]$Text)
    $parent = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [System.IO.Directory]::Exists($parent)) { [void][System.IO.Directory]::CreateDirectory($parent) }
    [System.IO.File]::WriteAllText($Path, $Text, $script:Utf8NoBom)
}

function Read-JsonFile {
    param([string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Write-TestConfig {
    param(
        [string]$Root,
        [string]$Archive,
        [string]$MachineName,
        [string]$DisplayName
    )
    $base = Join-Path $Root $MachineName
    $outbox = Join-Path $base 'outbox'
    $restore = Join-Path $base 'restore'
    $stateDir = Join-Path $base 'state'
    $logDir = Join-Path $base 'logs'
    $workDir = Join-Path $base 'work'
    foreach ($dir in @($outbox, $restore, $stateDir, $logDir, $workDir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
    $config = [ordered]@{
        machineName = $MachineName
        displayName = $DisplayName
        dropboxArchiveDir = $Archive
        backupOutboxDir = $outbox
        restoreDir = $restore
        stateDir = $stateDir
        logDir = $logDir
        workDir = $workDir
    }
    $configPath = Join-Path $Root ($MachineName + '.json')
    Write-TextFile -Path $configPath -Text ($config | ConvertTo-Json -Depth 5)
    return @{
        ConfigPath = $configPath
        Outbox = $outbox
        Restore = $restore
        StateDir = $stateDir
        LogDir = $logDir
        WorkDir = $workDir
        StateFile = (Join-Path $stateDir 'state.json')
        LogFile = (Join-Path $logDir 'sync.log')
        Config = $config
    }
}

function New-TestWorkspace {
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('TallySyncTests-' + [Guid]::NewGuid().ToString('N'))
    $archive = Join-Path $root 'Dropbox\TallySync\archive'
    [void][System.IO.Directory]::CreateDirectory($archive)
    $bestin = Write-TestConfig -Root $root -Archive $archive -MachineName 'bestin' -DisplayName 'Bestin'
    $john = Write-TestConfig -Root $root -Archive $archive -MachineName 'john' -DisplayName 'John'
    $ws = @{
        Root = $root
        Archive = $archive
        Bestin = $bestin
        John = $john
    }
    $script:CurrentWorkspace = $ws
    return $ws
}

function Invoke-TallySync {
    param(
        [string]$Operation = 'Upload',
        [string]$ConfigPath = '',
        [switch]$OmitConfigPath
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:PowerShellExe
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $script:EntryPoint + '" -Operation ' + $Operation
    if (-not $OmitConfigPath) { $argLine = $argLine + ' -ConfigPath "' + $ConfigPath + '"' }
    $psi.Arguments = $argLine
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $out = $outTask.Result
    $err = $errTask.Result
    $code = $proc.ExitCode
    $proc.Dispose()

    return [pscustomobject]@{
        ExitCode = $code
        StdOut = $out
        StdErr = $err
        StdOutTrim = $out.TrimEnd([char[]]@("`r", "`n"))
        StdErrTrim = $err.Trim()
    }
}

function Get-ArchiveSetDirs {
    param([string]$Archive)
    if (-not [System.IO.Directory]::Exists($Archive)) { return ,@() }
    $dirs = @([System.IO.Directory]::GetDirectories($Archive))
    return ,$dirs
}

function Assert-CleanInvocation {
    param($Result, [int]$ExpectedExitCode, [string]$ExpectedMessage, [string]$Context)
    Assert-Equal $ExpectedExitCode $Result.ExitCode ($Context + ' exit code')
    Assert-Equal $ExpectedMessage $Result.StdOutTrim ($Context + ' stdout message')
    Assert-Equal '' $Result.StdErrTrim ($Context + ' stderr should be empty')
}

function Assert-NoStageLeftovers {
    param($Machine, [string]$Context)
    if ([System.IO.Directory]::Exists($Machine.WorkDir)) {
        $leftovers = @([System.IO.Directory]::GetFileSystemEntries($Machine.WorkDir))
        Assert-Equal 0 $leftovers.Count ($Context + ' work staging cleaned up')
    }
}

function Format-ExpectedLocalTime {
    param([string]$CreatedUtc)
    $utc = [DateTime]::Parse($CreatedUtc, [System.Globalization.CultureInfo]::InvariantCulture, ([System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal))
    return $utc.ToLocalTime().ToString('d MMM yyyy h:mm tt', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-ExpectedDownloadMessage {
    param(
        [string]$DisplayName,
        [string]$SetId,
        [string]$CreatedUtc
    )
    return ('Downloaded backup from {0}: {1}, created {2}. Open Tally Restore.' -f $DisplayName, $SetId, (Format-ExpectedLocalTime -CreatedUtc $CreatedUtc))
}

function New-ArchiveSetFixture {
    param(
        [string]$Archive,
        [string]$SetId,
        [string]$MachineName,
        [string]$CreatedUtc,
        [hashtable]$Files,
        [switch]$UppercaseHash
    )
    $setDir = Join-Path $Archive $SetId
    [void][System.IO.Directory]::CreateDirectory($setDir)
    $names = [string[]]@($Files.Keys)
    [Array]::Sort($names, [System.StringComparer]::OrdinalIgnoreCase)
    $entries = New-Object System.Collections.ArrayList
    foreach ($name in $names) {
        $value = $Files[$name]
        if ($value -is [byte[]]) {
            $bytes = $value
        } else {
            $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$value)
        }
        [System.IO.File]::WriteAllBytes((Join-Path $setDir $name), $bytes)
        $hash = Get-Sha256Bytes -Bytes $bytes
        if ($UppercaseHash) { $hash = $hash.ToUpperInvariant() }
        [void]$entries.Add([ordered]@{
            name = $name
            size = [long]$bytes.Length
            sha256 = $hash
        })
    }
    $manifest = [ordered]@{
        schemaVersion = 1
        setId = $SetId
        machineName = $MachineName
        createdUtc = $CreatedUtc
        basedOnSetId = $null
        files = $entries.ToArray()
    }
    Write-TextFile -Path (Join-Path $setDir 'manifest.json') -Text ($manifest | ConvertTo-Json -Depth 10)
    return $setDir
}

function Get-ArchiveSnapshot {
    param([string]$Archive)
    $parts = New-Object System.Collections.ArrayList
    if ([System.IO.Directory]::Exists($Archive)) {
        $root = $Archive.TrimEnd([char[]]@('\', '/'))
        $dirs = [string[]]@([System.IO.Directory]::GetDirectories($Archive, '*', [System.IO.SearchOption]::AllDirectories))
        [Array]::Sort($dirs, [System.StringComparer]::OrdinalIgnoreCase)
        foreach ($d in $dirs) {
            [void]$parts.Add('D:' + $d.Substring($root.Length))
        }
        $files = [string[]]@([System.IO.Directory]::GetFiles($Archive, '*', [System.IO.SearchOption]::AllDirectories))
        [Array]::Sort($files, [System.StringComparer]::OrdinalIgnoreCase)
        foreach ($f in $files) {
            [void]$parts.Add('F:' + $f.Substring($root.Length) + ':' + (Get-FileSha256 -Path $f))
        }
    }
    return ($parts -join "`n")
}

function Assert-RestoreFiles {
    param(
        [string]$RestoreDir,
        [hashtable]$Expected,
        [string]$Context
    )
    Assert-True ([System.IO.Directory]::Exists($RestoreDir)) ($Context + ' restore folder exists')
    $files = [string[]]@([System.IO.Directory]::GetFiles($RestoreDir))
    Assert-Equal $Expected.Count $files.Count ($Context + ' restore file count')
    $dirs = [string[]]@([System.IO.Directory]::GetDirectories($RestoreDir))
    Assert-Equal 0 $dirs.Count ($Context + ' restore has no subfolders')
    foreach ($name in $Expected.Keys) {
        $path = Join-Path $RestoreDir $name
        Assert-True ([System.IO.File]::Exists($path)) ($Context + ' restore file exists ' + $name)
        if ([System.IO.File]::Exists($path)) {
            $value = $Expected[$name]
            if ($value -is [byte[]]) {
                $bytes = $value
            } else {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$value)
            }
            $info = New-Object System.IO.FileInfo($path)
            Assert-Equal ([long]$bytes.Length) ([long]$info.Length) ($Context + ' restore size ' + $name)
            Assert-Equal (Get-Sha256Bytes -Bytes $bytes) (Get-FileSha256 -Path $path) ($Context + ' restore content ' + $name)
        }
    }
}

function Start-ChildPowerShellScript {
    param(
        [string]$ScriptPath,
        [string[]]$Arguments
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:PowerShellExe
    $parts = New-Object System.Collections.ArrayList
    [void]$parts.Add('-NoProfile')
    [void]$parts.Add('-ExecutionPolicy')
    [void]$parts.Add('Bypass')
    [void]$parts.Add('-File')
    [void]$parts.Add('"' + $ScriptPath + '"')
    foreach ($a in @($Arguments)) {
        [void]$parts.Add('"' + [string]$a + '"')
    }
    $psi.Arguments = ($parts.ToArray([string]) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    return $proc
}

function Stop-ChildProcess {
    param($Process)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) {
            $Process.Kill()
            [void]$Process.WaitForExit(5000)
        }
    } catch { }
    try { $Process.Dispose() } catch { }
}

function Wait-ForFile {
    param(
        [string]$Path,
        [int]$TimeoutMs = 10000
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        if ([System.IO.File]::Exists($Path)) { return $true }
        Start-Sleep -Milliseconds 10
    }
    return $false
}

function Start-TallySyncProcess {
    param(
        [string]$Operation,
        [string]$ConfigPath
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:PowerShellExe
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $script:EntryPoint + '" -Operation ' + $Operation + ' -ConfigPath "' + $ConfigPath + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $proc = [System.Diagnostics.Process]::Start($psi)
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    return [pscustomobject]@{
        Process = $proc
        OutTask = $outTask
        ErrTask = $errTask
    }
}

function Complete-TallySyncProcess {
    param(
        $Handle,
        [int]$TimeoutMs = 180000
    )
    $proc = $Handle.Process
    $exited = $proc.WaitForExit($TimeoutMs)
    if (-not $exited) {
        try { $proc.Kill() } catch { }
        try { [void]$proc.WaitForExit(5000) } catch { }
    }
    $out = ''
    $err = ''
    try { $out = $Handle.OutTask.Result } catch { $out = '' }
    try { $err = $Handle.ErrTask.Result } catch { $err = '' }
    $code = -1
    try { $code = $proc.ExitCode } catch { $code = -1 }
    try { $proc.Dispose() } catch { }
    return [pscustomobject]@{
        TimedOut = (-not $exited)
        ExitCode = $code
        StdOut = $out
        StdErr = $err
        StdOutTrim = $out.TrimEnd([char[]]@("`r", "`n"))
        StdErrTrim = $err.Trim()
    }
}

function Test-LockFileHeld {
    param([string]$LockPath)
    if (-not [System.IO.File]::Exists($LockPath)) { return $false }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($LockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        return $false
    } catch {
        return $true
    } finally {
        if ($null -ne $fs) { try { $fs.Dispose() } catch { } }
    }
}

function Wait-ForLockHeld {
    param(
        [string]$LockPath,
        [int]$TimeoutMs = 15000
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        if (Test-LockFileHeld -LockPath $LockPath) { return $true }
        Start-Sleep -Milliseconds 5
    }
    return $false
}

function Wait-ForLockFree {
    param(
        [string]$LockPath,
        [int]$TimeoutMs = 10000
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        if (-not (Test-LockFileHeld -LockPath $LockPath)) { return $true }
        Start-Sleep -Milliseconds 10
    }
    return $false
}

function Get-DirectoryEntriesSnapshot {
    param([string]$Path)
    if (-not [System.IO.Directory]::Exists($Path)) { return '<absent>' }
    $entries = [string[]]@([System.IO.Directory]::GetFileSystemEntries($Path))
    [Array]::Sort($entries, [System.StringComparer]::OrdinalIgnoreCase)
    $names = New-Object System.Collections.ArrayList
    foreach ($e in $entries) {
        [void]$names.Add([System.IO.Path]::GetFileName($e))
    }
    return ($names.ToArray([string]) -join ',')
}

function Get-StateDirSnapshot {
    param($Machine)
    $parts = New-Object System.Collections.ArrayList
    [void]$parts.Add('entries=' + (Get-DirectoryEntriesSnapshot -Path $Machine.StateDir))
    if ([System.IO.File]::Exists($Machine.StateFile)) {
        [void]$parts.Add('state=' + (Get-FileSha256 -Path $Machine.StateFile))
    } else {
        [void]$parts.Add('state=<absent>')
    }
    return ($parts.ToArray([string]) -join ';')
}

function New-LockHolderScript {
    param([string]$Path)
    $lines = @(
        'param([string]$LockPath, [string]$ReadyFile, [string]$Mode, [string]$ReleaseFile)',
        '$ErrorActionPreference = ''Stop''',
        '$fs = $null',
        'try {',
        '    $fs = [System.IO.File]::Open($LockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)',
        '    [System.IO.File]::WriteAllText($ReadyFile, ''ready'')',
        '    if ($Mode -eq ''release'') {',
        '        $deadline = (Get-Date).AddSeconds(60)',
        '        while (-not [System.IO.File]::Exists($ReleaseFile) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 25 }',
        '    } else {',
        '        while ($true) { Start-Sleep -Milliseconds 50 }',
        '    }',
        '} finally {',
        '    if ($null -ne $fs) { $fs.Dispose() }',
        '}'
    )
    Write-TextFile -Path $Path -Text ($lines -join "`r`n")
}

function Start-LockHolder {
    param(
        $Machine,
        [string]$Root,
        [string]$Mode,
        [string]$Tag
    )
    $scriptPath = Join-Path $Root ('lock-holder-' + $Tag + '.ps1')
    New-LockHolderScript -Path $scriptPath
    $readyPath = Join-Path $Root ('lock-holder-' + $Tag + '.ready')
    $releasePath = Join-Path $Root ('lock-holder-' + $Tag + '.release')
    $lockPath = Join-Path $Machine.StateDir 'run.lock'
    $proc = Start-ChildPowerShellScript -ScriptPath $scriptPath -Arguments @($lockPath, $readyPath, $Mode, $releasePath)
    return [pscustomobject]@{
        Process = $proc
        LockPath = $lockPath
        ReadyPath = $readyPath
        ReleasePath = $releasePath
    }
}

function Write-ZeroFile {
    param(
        [string]$Path,
        [long]$Length
    )
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $fs.SetLength($Length)
        $fs.Flush()
    } finally {
        $fs.Dispose()
    }
}

function Test-SingleFilePre60Upload {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $bytes = [byte[]](0, 1, 2, 3, 255, 254, 65, 66, 67, 10, 13, 0, 200, 201, 77)
    $backupPath = Join-Path $m.Outbox 'TBK900.001'
    [System.IO.File]::WriteAllBytes($backupPath, $bytes)
    $unrelatedPath = Join-Path $m.Outbox 'notes.txt'
    Write-TextFile -Path $unrelatedPath -Text 'unrelated file must remain'
    [void][System.IO.Directory]::CreateDirectory((Join-Path $m.Outbox 'TBK900_dir.001'))

    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets.Count 'archive set count'
    $setDir = $sets[0]
    $setId = [System.IO.Path]::GetFileName($setDir)
    Assert-Match $setId '^\d{4}-\d{2}-\d{2}_\d{6}_bestin(?:_\d+)?$' 'archive folder set ID format'

    $expectedMessage = 'Uploaded backup from Bestin: ' + $setId + '. Dropbox is syncing to the other PC.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 0 -ExpectedMessage $expectedMessage -Context 'single upload'

    $manifestPath = Join-Path $setDir 'manifest.json'
    Assert-True ([System.IO.File]::Exists($manifestPath)) 'manifest exists'
    $manifest = Read-JsonFile -Path $manifestPath
    Assert-Equal 1 ([int]$manifest.schemaVersion) 'manifest schemaVersion'
    Assert-Equal $setId ([string]$manifest.setId) 'manifest setId matches folder'
    Assert-Equal 'bestin' ([string]$manifest.machineName) 'manifest machineName'
    Assert-Equal $null $manifest.basedOnSetId 'manifest basedOnSetId null for first upload'
    Assert-Match ([string]$manifest.createdUtc) '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$' 'manifest createdUtc UTC format'

    $files = @($manifest.files)
    Assert-Equal 1 $files.Count 'manifest files count'
    Assert-Equal 'TBK900.001' ([string]$files[0].name) 'manifest file name exact'
    Assert-Equal ([long]$bytes.Length) ([long]$files[0].size) 'manifest file size'
    $expectedHash = Get-Sha256Bytes -Bytes $bytes
    Assert-Equal $expectedHash ([string]$files[0].sha256) 'manifest sha256 lowercase'
    Assert-Match ([string]$files[0].sha256) '^[0-9a-f]{64}$' 'manifest sha256 hex format'

    $publishedPath = Join-Path $setDir 'TBK900.001'
    Assert-True ([System.IO.File]::Exists($publishedPath)) 'published backup file exists'
    Assert-Equal $expectedHash (Get-FileSha256 -Path $publishedPath) 'published backup content matches'

    Assert-False ([System.IO.File]::Exists($backupPath)) 'uploaded outbox file removed'
    Assert-True ([System.IO.File]::Exists($unrelatedPath)) 'unrelated outbox file remains'
    Assert-Equal 'unrelated file must remain' ([System.IO.File]::ReadAllText($unrelatedPath)) 'unrelated file content unchanged'
    Assert-NoStageLeftovers -Machine $m -Context 'single upload'

    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal 1 ([int]$state.schemaVersion) 'state schemaVersion'
    Assert-Equal $setId ([string]$state.lastUploadedSetId) 'state lastUploadedSetId'
    Assert-Equal $null $state.lastDownloadedSetId 'state lastDownloadedSetId null'
    Assert-Equal $setId ([string]$state.baseline.setId) 'state baseline setId'
    Assert-Equal 'bestin' ([string]$state.baseline.machineName) 'state baseline machineName'
    Assert-Equal ([string]$manifest.createdUtc) ([string]$state.baseline.createdUtc) 'state baseline createdUtc'
    Assert-Match ([string]$state.baseline.contentFingerprint) '^[0-9a-f]{64}$' 'state baseline fingerprint format'

    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'log has one line'
    Assert-Match $logLines[0] '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \|' 'log timestamp prefix'
    Assert-Contains $logLines[0] 'machine=bestin' 'log machine'
    Assert-Contains $logLines[0] 'operation=Upload' 'log operation'
    Assert-Contains $logLines[0] 'outcome=success' 'log outcome'
    Assert-Contains $logLines[0] ('setId=' + $setId) 'log set ID'
    Assert-Contains $logLines[0] $expectedMessage 'log message'
}

function Test-MultiFile60PlusUpload {
    $ws = New-TestWorkspace
    $m = $ws.John
    $contents = @{
        'TBK900_10000.002' = 'repeat backup'
        'TBK900.001' = 'pre-6 backup included too'
        'TBK900_10000.001' = 'v6 multi company backup bytes'
        'TBK900_04557.001' = 'v6 alternate five digit file'
    }
    foreach ($name in $contents.Keys) {
        Write-TextFile -Path (Join-Path $m.Outbox $name) -Text $contents[$name]
    }
    $unrelated = @('readme.txt', 'TBK800.001', 'TBK900.txt', 'TBK900_10000.zip')
    foreach ($u in $unrelated) {
        Write-TextFile -Path (Join-Path $m.Outbox $u) -Text 'ignore'
    }

    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets.Count 'archive set count'
    $setDir = $sets[0]
    $setId = [System.IO.Path]::GetFileName($setDir)
    Assert-Match $setId '^\d{4}-\d{2}-\d{2}_\d{6}_john(?:_\d+)?$' 'set ID uses john machine name and local timestamp'
    $expectedMessage = 'Uploaded backup from John: ' + $setId + '. Dropbox is syncing to the other PC.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 0 -ExpectedMessage $expectedMessage -Context 'multi-file upload'

    $manifest = Read-JsonFile -Path (Join-Path $setDir 'manifest.json')
    Assert-Equal 'john' ([string]$manifest.machineName) 'manifest machineName john'
    $files = @($manifest.files)
    $expectedOrder = @('TBK900.001', 'TBK900_04557.001', 'TBK900_10000.001', 'TBK900_10000.002')
    Assert-Equal $expectedOrder.Count $files.Count 'manifest file count'
    for ($i = 0; $i -lt $expectedOrder.Count; $i++) {
        $name = $expectedOrder[$i]
        Assert-Equal $name ([string]$files[$i].name) ('manifest file order index ' + $i)
        $expectedBytes = [System.Text.Encoding]::UTF8.GetBytes($contents[$name])
        Assert-Equal ([long]$expectedBytes.Length) ([long]$files[$i].size) ('manifest size ' + $name)
        Assert-Equal (Get-Sha256Bytes -Bytes $expectedBytes) ([string]$files[$i].sha256) ('manifest hash ' + $name)
        $published = Join-Path $setDir $name
        Assert-True ([System.IO.File]::Exists($published)) ('published file exists ' + $name)
        Assert-Equal (Get-Sha256Bytes -Bytes $expectedBytes) (Get-FileSha256 -Path $published) ('published content ' + $name)
        Assert-False ([System.IO.File]::Exists((Join-Path $m.Outbox $name))) ('outbox backup removed ' + $name)
    }
    foreach ($u in $unrelated) {
        Assert-True ([System.IO.File]::Exists((Join-Path $m.Outbox $u))) ('unrelated remains ' + $u)
    }
    Assert-NoStageLeftovers -Machine $m -Context 'multi-file upload'

    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $setId ([string]$state.lastUploadedSetId) 'state lastUploadedSetId'
    Assert-Equal 'john' ([string]$state.baseline.machineName) 'state baseline machineName'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'log line count'
    Assert-Contains $logLines[0] 'machine=john' 'log machine john'
    Assert-Contains $logLines[0] ('setId=' + $setId) 'log set ID'
    Assert-False ([System.IO.File]::Exists($ws.Bestin.StateFile)) 'other machine state untouched'
    Assert-False ([System.IO.File]::Exists($ws.Bestin.LogFile)) 'other machine log untouched'
}

function Test-SequentialUploadsHistoryAndBaseline {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $firstBytes = [System.Text.Encoding]::UTF8.GetBytes('backup one content')
    [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox 'TBK900.001'), $firstBytes)

    $res1 = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $sets1 = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets1.Count 'first upload archive set count'
    $setId1 = [System.IO.Path]::GetFileName($sets1[0])
    Assert-Equal 0 $res1.ExitCode 'first upload exit code'
    $state1 = Read-JsonFile -Path $m.StateFile
    $fingerprint1 = [string]$state1.baseline.contentFingerprint
    $manifest1Before = [System.IO.File]::ReadAllText((Join-Path $sets1[0] 'manifest.json'), [System.Text.Encoding]::UTF8)
    $logLinesBefore = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLinesBefore.Count 'first upload log line count'

    $secondBytes = [System.Text.Encoding]::UTF8.GetBytes('backup two different content')
    [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox 'TBK900_10000.001'), $secondBytes)
    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900_10000.002') -Text 'second backup extra file'
    $res2 = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res2.ExitCode 'second upload exit code'
    Assert-Equal '' $res2.StdErrTrim 'second upload stderr empty'

    $sets2 = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 2 $sets2.Count 'archive history has two sets'
    $setId2 = [System.IO.Path]::GetFileName($sets2[1])
    if ($setId2 -eq $setId1) {
        $setId2 = [System.IO.Path]::GetFileName($sets2[0])
    }
    Assert-True ($setId2 -ne $setId1) 'second upload set ID differs from first'
    Assert-Equal ('Uploaded backup from Bestin: ' + $setId2 + '. Dropbox is syncing to the other PC.') $res2.StdOutTrim 'second upload message'

    $manifest1After = [System.IO.File]::ReadAllText((Join-Path $sets1[0] 'manifest.json'), [System.Text.Encoding]::UTF8)
    Assert-Equal $manifest1Before $manifest1After 'first archive manifest unchanged after second upload'
    $firstPublished = Join-Path $sets1[0] 'TBK900.001'
    Assert-Equal (Get-Sha256Bytes -Bytes $firstBytes) (Get-FileSha256 -Path $firstPublished) 'first set content preserved'

    $setDir2 = Join-Path $ws.Archive $setId2
    $manifest2 = Read-JsonFile -Path (Join-Path $setDir2 'manifest.json')
    Assert-Equal $setId1 ([string]$manifest2.basedOnSetId) 'second manifest basedOnSetId equals first set ID'
    $files2 = @($manifest2.files)
    Assert-Equal 2 $files2.Count 'second manifest file count'
    Assert-Equal 'TBK900_10000.001' ([string]$files2[0].name) 'second manifest first file sorted'
    Assert-Equal 'TBK900_10000.002' ([string]$files2[1].name) 'second manifest second file sorted'

    $state2 = Read-JsonFile -Path $m.StateFile
    Assert-Equal $setId2 ([string]$state2.lastUploadedSetId) 'state lastUploadedSetId updated'
    Assert-Equal $setId2 ([string]$state2.baseline.setId) 'state baseline setId updated'
    Assert-True ([string]$state2.baseline.contentFingerprint -ne $fingerprint1) 'state fingerprint changed for different content'
    Assert-Equal $null $state2.lastDownloadedSetId 'state lastDownloadedSetId preserved null'

    $logLinesAfter = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLinesAfter.Count 'log appended second line'
    Assert-Equal $logLinesBefore[0] $logLinesAfter[0] 'log first line unchanged append-only'
    Assert-Contains $logLinesAfter[1] ('setId=' + $setId2) 'second log set ID'
    Assert-NoStageLeftovers -Machine $m -Context 'sequential uploads'
}

function Test-TwoMachinesSharedArchiveIdenticalContent {
    $ws = New-TestWorkspace
    $b = $ws.Bestin
    $j = $ws.John
    $bytes = [System.Text.Encoding]::UTF8.GetBytes('shared identical backup content')
    [System.IO.File]::WriteAllBytes((Join-Path $b.Outbox 'TBK900_10000.001'), $bytes)
    [System.IO.File]::WriteAllBytes((Join-Path $j.Outbox 'TBK900_10000.001'), $bytes)

    $resB = Invoke-TallySync -Operation Upload -ConfigPath $b.ConfigPath
    $stateB = Read-JsonFile -Path $b.StateFile
    $fpB = [string]$stateB.baseline.contentFingerprint
    Assert-Equal 0 $resB.ExitCode 'bestin upload exit code'
    $bestinSetId = [string]$stateB.lastUploadedSetId
    $manifestB = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $bestinSetId) 'manifest.json')
    $resJD = Invoke-TallySync -Operation Download -ConfigPath $j.ConfigPath
    $expectedJD = Get-ExpectedDownloadMessage -DisplayName 'Bestin' -SetId $bestinSetId -CreatedUtc ([string]$manifestB.createdUtc)
    Assert-CleanInvocation -Result $resJD -ExpectedExitCode 0 -ExpectedMessage $expectedJD -Context 'john download before identical upload'
    $stateJDownload = Read-JsonFile -Path $j.StateFile
    Assert-Equal $bestinSetId ([string]$stateJDownload.lastDownloadedSetId) 'john downloaded bestin set'
    Assert-Equal $bestinSetId ([string]$stateJDownload.baseline.setId) 'john baseline set from download'
    Assert-Equal $fpB ([string]$stateJDownload.baseline.contentFingerprint) 'john downloaded fingerprint equals bestin uploaded fingerprint'
    $resJ = Invoke-TallySync -Operation Upload -ConfigPath $j.ConfigPath
    Assert-Equal 0 $resJ.ExitCode 'john upload exit code'
    $stateJ = Read-JsonFile -Path $j.StateFile
    $fpJ = [string]$stateJ.baseline.contentFingerprint
    Assert-Equal $bestinSetId ([string]$stateJ.lastDownloadedSetId) 'john lastDownloadedSetId preserved after identical upload'
    Assert-Equal $fpB ([string]$stateJ.baseline.contentFingerprint) 'john uploaded fingerprint equals bestin uploaded fingerprint'

    Assert-Equal $fpB $fpJ 'content fingerprint same across machines for identical content'
    Assert-Match $fpB '^[0-9a-f]{64}$' 'fingerprint lowercase hex'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 2 $sets.Count 'two archive sets exist'
    $names = @($sets | ForEach-Object { [System.IO.Path]::GetFileName($_) })
    $bestinSet = @($names | Where-Object { $_ -like '*_bestin' -or $_ -match '_bestin_\d+$' })
    $johnSet = @($names | Where-Object { $_ -like '*_john' -or $_ -match '_john_\d+$' })
    Assert-Equal 1 $bestinSet.Count 'one bestin set'
    Assert-Equal 1 $johnSet.Count 'one john set'
    Assert-Equal ([string]$stateB.lastUploadedSetId) ([string]$bestinSet[0]) 'bestin state set ID matches folder'
    Assert-Equal ([string]$stateJ.lastUploadedSetId) ([string]$johnSet[0]) 'john state set ID matches folder'
    Assert-True ([System.IO.File]::Exists($b.LogFile)) 'bestin log exists'
    Assert-True ([System.IO.File]::Exists($j.LogFile)) 'john log exists'
    Assert-Contains ([System.IO.File]::ReadAllText($b.LogFile)) 'machine=bestin' 'bestin log identity'
    Assert-Contains ([System.IO.File]::ReadAllText($j.LogFile)) 'machine=john' 'john log identity'
}

function Test-NoBackupFilesRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $unrelated = Join-Path $m.Outbox 'notes.txt'
    Write-TextFile -Path $unrelated -Text 'not a tally backup'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expected = 'No Tally backup found. Run Tally Backup first, then click Upload again.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'no backup'
    Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'no archive sets created'
    Assert-True ([System.IO.File]::Exists($unrelated)) 'unrelated outbox file untouched'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on refusal'
    Assert-NoStageLeftovers -Machine $m -Context 'no backup'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'refusal logged once'
    Assert-Contains $logLines[0] 'machine=bestin' 'refusal log machine'
    Assert-Contains $logLines[0] 'operation=Upload' 'refusal log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'refusal log outcome'
    Assert-Contains $logLines[0] $expected 'refusal log message'
}

function Test-MissingOutboxFolder {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    [System.IO.Directory]::Delete($m.Outbox, $true)
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expected = 'Backup folder not found at ' + $m.Outbox + ". Check Tally's backup destination and try again."
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'missing outbox'
    Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'no archive sets created'
    Assert-False ([System.IO.Directory]::Exists($m.Outbox)) 'missing outbox not recreated'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created'
    Assert-True ([System.IO.File]::Exists($m.LogFile)) 'missing outbox logged'
    $logLine = [System.IO.File]::ReadAllText($m.LogFile)
    Assert-Contains $logLine 'operation=Upload' 'missing outbox log operation'
    Assert-Contains $logLine 'outcome=refusal' 'missing outbox log outcome'
    Assert-Contains $logLine $expected 'missing outbox log message'
}

function Test-MissingArchiveFolder {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $backupPath = Join-Path $m.Outbox 'TBK900.001'
    Write-TextFile -Path $backupPath -Text 'backup stays put'
    [System.IO.Directory]::Delete($ws.Archive, $true)
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expected = 'Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'missing archive'
    Assert-False ([System.IO.Directory]::Exists($ws.Archive)) 'missing archive not recreated'
    Assert-True ([System.IO.File]::Exists($backupPath)) 'outbox file untouched'
    Assert-Equal 'backup stays put' ([System.IO.File]::ReadAllText($backupPath)) 'outbox file content unchanged'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created'
    Assert-True ([System.IO.File]::Exists($m.LogFile)) 'missing archive logged'
    $logLine = [System.IO.File]::ReadAllText($m.LogFile)
    Assert-Contains $logLine 'outcome=refusal' 'missing archive log outcome'
    Assert-Contains $logLine $expected 'missing archive log message'
}

function Test-InvalidOrMissingConfig {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $backupPath = Join-Path $m.Outbox 'TBK900.001'
    Write-TextFile -Path $backupPath -Text 'must remain untouched'
    $notSetup = 'Tally Sync is not set up correctly. Check C:\TallySync\tally-sync.config.json.'
    $logBeforeExists = [System.IO.File]::Exists($m.LogFile)
    $stateBefore = Get-StateDirSnapshot -Machine $m

    $missingConfig = Join-Path $ws.Root 'does-not-exist.json'
    $res1 = Invoke-TallySync -Operation Upload -ConfigPath $missingConfig
    Assert-CleanInvocation -Result $res1 -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context 'missing config'
    Assert-False ([System.IO.File]::Exists($m.LogFile)) 'missing config writes no log'

    $malformedConfig = Join-Path $ws.Root 'malformed.json'
    Write-TextFile -Path $malformedConfig -Text '{ this is not valid json'
    $res2 = Invoke-TallySync -Operation Upload -ConfigPath $malformedConfig
    Assert-CleanInvocation -Result $res2 -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context 'malformed config'
    Assert-False ([System.IO.File]::Exists($m.LogFile)) 'malformed config writes no log'

    $incompleteConfig = Join-Path $ws.Root 'incomplete.json'
    $bad = [ordered]@{ machineName = 'bestin'; displayName = 'Bestin' }
    Write-TextFile -Path $incompleteConfig -Text ($bad | ConvertTo-Json -Depth 5)
    $res3 = Invoke-TallySync -Operation Upload -ConfigPath $incompleteConfig
    Assert-CleanInvocation -Result $res3 -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context 'incomplete config'

    $relativeConfig = Join-Path $ws.Root 'relative.json'
    $cfgRel = [ordered]@{
        machineName = 'bestin'
        displayName = 'Bestin'
        dropboxArchiveDir = $ws.Archive
        backupOutboxDir = 'relative\outbox'
        restoreDir = $m.Restore
        stateDir = $m.StateDir
        logDir = $m.LogDir
        workDir = $m.WorkDir
    }
    Write-TextFile -Path $relativeConfig -Text ($cfgRel | ConvertTo-Json -Depth 5)
    $res4 = Invoke-TallySync -Operation Upload -ConfigPath $relativeConfig
    Assert-CleanInvocation -Result $res4 -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context 'relative path config'

    $pathVariants = @(
        @{ Name = 'root-relative path config'; Value = '\outbox' },
        @{ Name = 'drive-relative path config'; Value = 'C:outbox' }
    )
    $variantIndex = 0
    foreach ($variant in $pathVariants) {
        $variantIndex = $variantIndex + 1
        $badCfg = [ordered]@{
            machineName = 'bestin'
            displayName = 'Bestin'
            dropboxArchiveDir = $ws.Archive
            backupOutboxDir = $variant.Value
            restoreDir = $m.Restore
            stateDir = $m.StateDir
            logDir = $m.LogDir
            workDir = $m.WorkDir
        }
        $variantPath = Join-Path $ws.Root ('path-variant-' + $variantIndex + '.json')
        Write-TextFile -Path $variantPath -Text ($badCfg | ConvertTo-Json -Depth 5)
        $variantRes = Invoke-TallySync -Operation Upload -ConfigPath $variantPath
        Assert-CleanInvocation -Result $variantRes -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context $variant.Name
    }

    $wrongCaseConfig = Join-Path $ws.Root 'wrong-case-field.json'
    $wrongCaseRaw = [System.IO.File]::ReadAllText($m.ConfigPath, [System.Text.Encoding]::UTF8)
    $wrongCaseRaw = $wrongCaseRaw.Replace('"machineName"', '"MachineName"')
    Write-TextFile -Path $wrongCaseConfig -Text $wrongCaseRaw
    $resWrongCase = Invoke-TallySync -Operation Upload -ConfigPath $wrongCaseConfig
    Assert-CleanInvocation -Result $resWrongCase -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context 'wrong-case config field'

    Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'invalid config creates no archive set'
    Assert-True ([System.IO.File]::Exists($backupPath)) 'invalid config leaves outbox untouched'
    Assert-Equal 'must remain untouched' ([System.IO.File]::ReadAllText($backupPath)) 'invalid config leaves outbox content untouched'
    Assert-Equal $stateBefore (Get-StateDirSnapshot -Machine $m) 'invalid config leaves state dir untouched'
    Assert-Equal '' (Get-DirectoryEntriesSnapshot -Path $m.WorkDir) 'invalid config leaves work dir untouched'
    Assert-Equal $logBeforeExists ([System.IO.File]::Exists($m.LogFile)) 'invalid config does not create log'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'invalid config does not create state'
}

function Test-LockedOutboxFile {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $firstPath = Join-Path $m.Outbox 'TBK900_10000.001'
    $secondPath = Join-Path $m.Outbox 'TBK900_10000.002'
    Write-TextFile -Path $firstPath -Text 'locked backup content'
    Write-TextFile -Path $secondPath -Text 'unlocked backup content'
    $handle = $null
    try {
        $handle = [System.IO.File]::Open($firstPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
        $expected = 'The backup file is still being written or open. Close Tally and try Upload again.'
        Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'locked outbox file'
    } finally {
        if ($null -ne $handle) { $handle.Dispose() }
    }
    Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'locked file creates no archive set'
    Assert-True ([System.IO.File]::Exists($firstPath)) 'locked outbox file remains'
    Assert-Equal 'locked backup content' ([System.IO.File]::ReadAllText($firstPath)) 'locked file content unchanged'
    Assert-True ([System.IO.File]::Exists($secondPath)) 'other outbox file remains'
    Assert-Equal 'unlocked backup content' ([System.IO.File]::ReadAllText($secondPath)) 'other outbox file content unchanged'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on locked refusal'
    Assert-NoStageLeftovers -Machine $m -Context 'locked outbox file'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'locked refusal logged once'
    Assert-Contains $logLines[0] 'outcome=refusal' 'locked refusal log outcome'
    Assert-Contains $logLines[0] $expected 'locked refusal log message'
}

function Test-DefaultConfigPathMissing {
    $defaultPath = 'C:\TallySync\tally-sync.config.json'
    if ([System.IO.File]::Exists($defaultPath)) {
        Write-Host '  SKIP: C:\TallySync\tally-sync.config.json exists on this machine; not invoking default config path.'
        return
    }
    $res = Invoke-TallySync -Operation Upload -OmitConfigPath
    $notSetup = 'Tally Sync is not set up correctly. Check C:\TallySync\tally-sync.config.json.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $notSetup -Context 'default config path missing'
}

function Test-ConfigTemplatesHaveAllFields {
    $required = @('machineName', 'displayName', 'dropboxArchiveDir', 'backupOutboxDir', 'restoreDir', 'stateDir', 'logDir', 'workDir')
    foreach ($item in @(@{ File = 'bestin.json'; Machine = 'bestin'; Display = 'Bestin' }, @{ File = 'john.json'; Machine = 'john'; Display = 'John' })) {
        $path = Join-Path $script:RepoRoot ('config\' + $item.File)
        Assert-True ([System.IO.File]::Exists($path)) ('template exists ' + $item.File)
        $cfg = Read-JsonFile -Path $path
        foreach ($field in $required) {
            $prop = $cfg.PSObject.Properties[$field]
            Assert-True ($null -ne $prop) ($item.File + ' has field ' + $field)
            if ($null -ne $prop) {
                Assert-True ($prop.Value -is [string] -and -not [string]::IsNullOrWhiteSpace($prop.Value)) ($item.File + ' field nonempty ' + $field)
            }
        }
        Assert-Equal $item.Machine ([string]$cfg.machineName) ($item.File + ' machineName')
        Assert-Equal $item.Display ([string]$cfg.displayName) ($item.File + ' displayName')
    }
}

function Test-UploadDownloadRoundTripBothDirections {
    $ws = New-TestWorkspace
    $b = $ws.Bestin
    $j = $ws.John

    $bBytes = [System.Text.Encoding]::UTF8.GetBytes('bestin backup content v6')
    [System.IO.File]::WriteAllBytes((Join-Path $b.Outbox 'TBK900_10000.001'), $bBytes)
    $upB = Invoke-TallySync -Operation Upload -ConfigPath $b.ConfigPath
    Assert-Equal 0 $upB.ExitCode 'bestin upload exit code'
    $stateB = Read-JsonFile -Path $b.StateFile
    $setB = [string]$stateB.lastUploadedSetId
    $manifestB = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $setB) 'manifest.json')

    [System.IO.Directory]::Delete($j.Restore, $true)
    Assert-False ([System.IO.Directory]::Exists($j.Restore)) 'john restore absent before download'
    $snapBeforeJ = Get-ArchiveSnapshot -Archive $ws.Archive
    $downJ = Invoke-TallySync -Operation Download -ConfigPath $j.ConfigPath
    $expectedJ = Get-ExpectedDownloadMessage -DisplayName 'Bestin' -SetId $setB -CreatedUtc ([string]$manifestB.createdUtc)
    Assert-CleanInvocation -Result $downJ -ExpectedExitCode 0 -ExpectedMessage $expectedJ -Context 'bestin to john download'
    Assert-RestoreFiles -RestoreDir $j.Restore -Expected @{ 'TBK900_10000.001' = $bBytes } -Context 'john restore'
    Assert-Equal $snapBeforeJ (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged after john download'
    $stateJ = Read-JsonFile -Path $j.StateFile
    Assert-Equal 1 ([int]$stateJ.schemaVersion) 'john state schemaVersion'
    Assert-Equal $null $stateJ.lastUploadedSetId 'john lastUploadedSetId null'
    Assert-Equal $setB ([string]$stateJ.lastDownloadedSetId) 'john lastDownloadedSetId'
    Assert-Equal $setB ([string]$stateJ.baseline.setId) 'john baseline setId'
    Assert-Equal 'bestin' ([string]$stateJ.baseline.machineName) 'john baseline machineName'
    Assert-Equal ([string]$manifestB.createdUtc) ([string]$stateJ.baseline.createdUtc) 'john baseline createdUtc'
    Assert-Equal ([string]$stateB.baseline.contentFingerprint) ([string]$stateJ.baseline.contentFingerprint) 'john baseline fingerprint matches same content upload'
    $logJ = @([System.IO.File]::ReadAllLines($j.LogFile))
    Assert-Equal 1 $logJ.Count 'john log one line'
    Assert-Contains $logJ[0] 'machine=john' 'john log machine'
    Assert-Contains $logJ[0] 'operation=Download' 'john log operation'
    Assert-Contains $logJ[0] 'outcome=success' 'john log outcome'
    Assert-Contains $logJ[0] ('setId=' + $setB) 'john log set ID'
    Assert-Contains $logJ[0] $expectedJ 'john log message'
    Assert-NoStageLeftovers -Machine $j -Context 'john download'

    $jBytes = [System.Text.Encoding]::UTF8.GetBytes('john backup pre-6')
    Start-Sleep -Milliseconds 1100
    [System.IO.File]::WriteAllBytes((Join-Path $j.Outbox 'TBK900.001'), $jBytes)
    $upJ = Invoke-TallySync -Operation Upload -ConfigPath $j.ConfigPath
    Assert-Equal 0 $upJ.ExitCode 'john upload exit code'
    $stateJ2 = Read-JsonFile -Path $j.StateFile
    $setJ = [string]$stateJ2.lastUploadedSetId
    Assert-Equal $setB ([string]$stateJ2.lastDownloadedSetId) 'john lastDownloadedSetId preserved after upload'
    $manifestJ = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $setJ) 'manifest.json')

    Write-TextFile -Path (Join-Path $b.Restore 'stale-old.txt') -Text 'old restore file'
    $snapBeforeB = Get-ArchiveSnapshot -Archive $ws.Archive
    $downB = Invoke-TallySync -Operation Download -ConfigPath $b.ConfigPath
    $expectedB = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $setJ -CreatedUtc ([string]$manifestJ.createdUtc)
    Assert-CleanInvocation -Result $downB -ExpectedExitCode 0 -ExpectedMessage $expectedB -Context 'john to bestin download'
    Assert-RestoreFiles -RestoreDir $b.Restore -Expected @{ 'TBK900.001' = $jBytes } -Context 'bestin restore'
    Assert-Equal $snapBeforeB (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged after bestin download'
    $stateB2 = Read-JsonFile -Path $b.StateFile
    Assert-Equal $setB ([string]$stateB2.lastUploadedSetId) 'bestin lastUploadedSetId preserved'
    Assert-Equal $setJ ([string]$stateB2.lastDownloadedSetId) 'bestin lastDownloadedSetId updated'
    Assert-Equal $setJ ([string]$stateB2.baseline.setId) 'bestin baseline setId updated'
    Assert-Equal 'john' ([string]$stateB2.baseline.machineName) 'bestin baseline machineName'
    Assert-Equal ([string]$manifestJ.createdUtc) ([string]$stateB2.baseline.createdUtc) 'bestin baseline createdUtc'
    Assert-Equal ([string]$stateJ2.baseline.contentFingerprint) ([string]$stateB2.baseline.contentFingerprint) 'bestin baseline fingerprint matches same content upload'
    $logB = @([System.IO.File]::ReadAllLines($b.LogFile))
    Assert-Equal 2 $logB.Count 'bestin log has two lines across invocations'
    Assert-Contains $logB[0] 'operation=Upload' 'bestin first log upload'
    Assert-Contains $logB[0] 'outcome=success' 'bestin first log success'
    Assert-Contains $logB[1] 'operation=Download' 'bestin second log download'
    Assert-Contains $logB[1] 'outcome=success' 'bestin second log success'
    Assert-Contains $logB[1] ('setId=' + $setJ) 'bestin download log set ID'
    Assert-NoStageLeftovers -Machine $b -Context 'bestin download'
}

function Test-DownloadSelectsNewestCreatedUtcNotFolderName {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $noManifest = Join-Path $ws.Archive '0000_incomplete'
    [void][System.IO.Directory]::CreateDirectory($noManifest)
    Write-TextFile -Path (Join-Path $noManifest 'TBK900.001') -Text 'unpublished bytes'

    $oldId = 'zzzz_old_set'
    $newId = 'aaaa_new_set'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $oldId -MachineName 'bestin' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900.001' = 'old backup bytes' })
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $newId -MachineName 'john' -CreatedUtc '2026-12-23T11:00:00Z' -Files @{ 'TBK900.001' = 'new backup bytes' })

    $before = Get-ArchiveSnapshot -Archive $ws.Archive
    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $newId -CreatedUtc '2026-12-23T11:00:00Z'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 0 -ExpectedMessage $expected -Context 'newest createdUtc selection'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'TBK900.001' = 'new backup bytes' } -Context 'newest selection restore'
    Assert-Equal $before (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged newest selection'
    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $newId ([string]$state.lastDownloadedSetId) 'state lastDownloadedSetId newest'
    Assert-Equal 'john' ([string]$state.baseline.machineName) 'state baseline machine newest'
    Assert-Equal '2026-12-23T11:00:00Z' ([string]$state.baseline.createdUtc) 'state baseline createdUtc newest'
    Assert-NoStageLeftovers -Machine $m -Context 'newest selection'
}

function Test-DownloadTieBreaksBySetIdOrdinal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $idLow = '2026-12-23_120000_aaa'
    $idHigh = '2026-12-23_120000_zzz'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $idHigh -MachineName 'john' -CreatedUtc '2026-12-23T12:00:00Z' -Files @{ 'TBK900_10000.001' = 'higher setId ordinal wins' })
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $idLow -MachineName 'bestin' -CreatedUtc '2026-12-23T12:00:00Z' -Files @{ 'TBK900_10000.001' = 'lower setId ordinal loses' })

    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $idHigh -CreatedUtc '2026-12-23T12:00:00Z'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 0 -ExpectedMessage $expected -Context 'setId tie-break'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'TBK900_10000.001' = 'higher setId ordinal wins' } -Context 'tie-break restore'
    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $idHigh ([string]$state.lastDownloadedSetId) 'tie-break selected id'
    Assert-NoStageLeftovers -Machine $m -Context 'setId tie-break'
}

function Test-DownloadMultiFileExactNamesAndArchiveUnchanged {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $setId = '2026-12-23_130000_john'
    $contents = @{
        'TBK900_10000.001' = 'multi-company combined backup bytes'
        'TBK900.001' = 'pre-6.0 backup bytes'
        'TBK900_10000.002' = 'repeat backup bytes'
    }
    $setDir = New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'john' -CreatedUtc '2026-12-23T13:00:00Z' -Files $contents -UppercaseHash
    $unlisted = Join-Path $setDir 'not-listed.txt'
    Write-TextFile -Path $unlisted -Text 'archive extra file must not be copied'

    Write-TextFile -Path (Join-Path $m.Restore 'old-extra.txt') -Text 'old restore extra'
    Write-TextFile -Path (Join-Path $m.Restore 'TBK900.001') -Text 'old version of same name'
    $oldSub = Join-Path $m.Restore 'old-sub'
    [void][System.IO.Directory]::CreateDirectory($oldSub)
    Write-TextFile -Path (Join-Path $oldSub 'nested.txt') -Text 'old nested file'

    $before = Get-ArchiveSnapshot -Archive $ws.Archive
    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $setId -CreatedUtc '2026-12-23T13:00:00Z'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 0 -ExpectedMessage $expected -Context 'multi-file download'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected $contents -Context 'multi-file restore'
    Assert-Equal $before (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive byte-for-byte unchanged multi-file download'
    Assert-True ([System.IO.File]::Exists($unlisted)) 'archive unlisted file still exists'
    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $setId ([string]$state.lastDownloadedSetId) 'multi-file state set ID'
    Assert-Equal 'john' ([string]$state.baseline.machineName) 'multi-file baseline machine'
    Assert-NoStageLeftovers -Machine $m -Context 'multi-file download'
}

function Test-DownloadValidationFailuresNoFallback {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $oldId = '2026-12-23_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $oldId -MachineName 'bestin' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900.001' = 'older valid backup' })
    $newId = '2026-12-23_110000_john'
    $expectedBytes = [System.Text.Encoding]::UTF8.GetBytes('newer backup bytes expected')
    $newDir = New-ArchiveSetFixture -Archive $ws.Archive -SetId $newId -MachineName 'john' -CreatedUtc '2026-12-23T11:00:00Z' -Files @{ 'TBK900_10000.001' = $expectedBytes }
    $fileName = 'TBK900_10000.001'
    $filePath = Join-Path $newDir $fileName
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    $expectedMessage = 'The newest backup from John is still syncing. Wait for Dropbox to finish, then click Download again.'

    Remove-Item -Path $filePath -Force
    $snap1 = Get-ArchiveSnapshot -Archive $ws.Archive
    $res1 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-CleanInvocation -Result $res1 -ExpectedExitCode 1 -ExpectedMessage $expectedMessage -Context 'missing listed file'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'restore after missing file'
    Assert-Equal $snap1 (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged missing file refusal'

    [System.IO.File]::WriteAllBytes($filePath, [byte[]](1, 2, 3))
    $snap2 = Get-ArchiveSnapshot -Archive $ws.Archive
    $res2 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-CleanInvocation -Result $res2 -ExpectedExitCode 1 -ExpectedMessage $expectedMessage -Context 'wrong-size listed file'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'restore after wrong size'
    Assert-Equal $snap2 (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged wrong size refusal'

    $wrongBytes = New-Object byte[] $expectedBytes.Length
    for ($i = 0; $i -lt $wrongBytes.Length; $i++) { $wrongBytes[$i] = 90 }
    [System.IO.File]::WriteAllBytes($filePath, $wrongBytes)
    $snap3 = Get-ArchiveSnapshot -Archive $ws.Archive
    $res3 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-CleanInvocation -Result $res3 -ExpectedExitCode 1 -ExpectedMessage $expectedMessage -Context 'wrong-hash listed file'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'restore after wrong hash'
    Assert-Equal $snap3 (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged wrong hash refusal'

    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on validation refusals'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 3 $logLines.Count 'validation refusals logged three times'
    Assert-Contains $logLines[0] 'Listed file is missing' 'missing file log technical reason'
    Assert-Contains $logLines[1] 'Listed file size mismatch' 'wrong-size file log technical reason'
    Assert-Contains $logLines[2] 'Listed file hash mismatch' 'wrong-hash file log technical reason'
    foreach ($line in $logLines) {
        Assert-Contains $line 'machine=bestin' 'validation log machine'
        Assert-Contains $line 'operation=Download' 'validation log operation'
        Assert-Contains $line 'outcome=refusal' 'validation log outcome'
        Assert-Contains $line ('setId=' + $newId) 'validation log set ID'
        Assert-Contains $line $expectedMessage 'validation log message'
    }
    Assert-NoStageLeftovers -Machine $m -Context 'validation failures'
}

function Test-DownloadNoBackupsRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $inProgress = Join-Path $ws.Archive 'in-progress-no-manifest'
    [void][System.IO.Directory]::CreateDirectory($inProgress)
    Write-TextFile -Path (Join-Path $inProgress 'TBK900.001') -Text 'partial unpublished bytes'
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    $before = Get-ArchiveSnapshot -Archive $ws.Archive
    $expected = 'No backup found in Dropbox yet. Upload a backup from one of the PCs first.'
    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'no dropbox backups'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'no backups restore untouched'
    Assert-Equal $before (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged no backups'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'no state on no backups'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'no backups logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'no backups log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'no backups log outcome'
    Assert-Contains $logLines[0] 'setId= |' 'no backups log empty set ID'
    Assert-Contains $logLines[0] $expected 'no backups log message'
    Assert-NoStageLeftovers -Machine $m -Context 'no backups'
}

function Test-DownloadRestoreLockedRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $setId = '2026-12-23_140000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'john' -CreatedUtc '2026-12-23T14:00:00Z' -Files @{ 'TBK900_10000.001' = 'new backup for locked restore test' })
    $existingPath = Join-Path $m.Restore 'TBK900_10000.001'
    Write-TextFile -Path $existingPath -Text 'existing restore locked'
    Write-TextFile -Path (Join-Path $m.Restore 'other.txt') -Text 'other existing restore'
    $before = Get-ArchiveSnapshot -Archive $ws.Archive
    $expected = 'Close Tally, then click Download again.'
    $handle = $null
    try {
        $handle = [System.IO.File]::Open($existingPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'locked restore file'
    } finally {
        if ($null -ne $handle) { $handle.Dispose() }
    }
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'TBK900_10000.001' = 'existing restore locked'; 'other.txt' = 'other existing restore' } -Context 'locked restore untouched'
    Assert-Equal $before (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged locked restore'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on locked restore'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'locked restore logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'locked restore log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'locked restore log outcome'
    Assert-Contains $logLines[0] ('setId=' + $setId) 'locked restore log set ID'
    Assert-Contains $logLines[0] $expected 'locked restore log message'
    Assert-NoStageLeftovers -Machine $m -Context 'locked restore'
}

function Test-DownloadMissingArchiveRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    [System.IO.Directory]::Delete($ws.Archive, $true)
    $expected = 'Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline.'
    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'missing archive download'
    Assert-False ([System.IO.Directory]::Exists($ws.Archive)) 'missing archive not recreated by download'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'missing archive restore untouched'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on missing archive download'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'missing archive download logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'missing archive download log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'missing archive download log outcome'
    Assert-Contains $logLines[0] $expected 'missing archive download log message'
}

function Test-DownloadMalformedManifestNoFallback {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $oldId = '2026-12-23_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $oldId -MachineName 'bestin' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900.001' = 'older valid backup' })
    $badDir = Join-Path $ws.Archive 'zzzz_bad_manifest'
    [void][System.IO.Directory]::CreateDirectory($badDir)
    Write-TextFile -Path (Join-Path $badDir 'manifest.json') -Text '{ this is not valid json'
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    $before = Get-ArchiveSnapshot -Archive $ws.Archive
    $expected = 'The newest backup is still syncing. Wait for Dropbox to finish, then click Download again.'
    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'malformed manifest'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'malformed manifest restore untouched'
    Assert-Equal $before (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged malformed manifest'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on malformed manifest'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'malformed manifest logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'malformed manifest log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'malformed manifest log outcome'
    Assert-Contains $logLines[0] $expected 'malformed manifest log message'
    Assert-Contains $logLines[0] 'not valid JSON' 'malformed manifest log technical reason'
    Assert-Contains $logLines[0] 'zzzz_bad_manifest' 'malformed manifest log folder'
}

function Test-DownloadInvalidManifestSchemasNoFallback {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $oldId = '2026-12-23_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $oldId -MachineName 'bestin' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900.001' = 'older valid backup' })
    $newId = '2026-12-23_110000_john'
    $newDir = New-ArchiveSetFixture -Archive $ws.Archive -SetId $newId -MachineName 'john' -CreatedUtc '2026-12-23T11:00:00Z' -Files @{ 'TBK900_10000.001' = 'newer backup with schema variants' }
    $manifestPath = Join-Path $newDir 'manifest.json'
    $rawBase = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    $expected = 'The newest backup from John is still syncing. Wait for Dropbox to finish, then click Download again.'

    $variants = New-Object System.Collections.ArrayList

    $obj = $rawBase | ConvertFrom-Json
    $obj.schemaVersion = 2
    [void]$variants.Add(@{ Name = 'unsupported schemaVersion'; Json = ($obj | ConvertTo-Json -Depth 10); Detail = 'Unsupported manifest schemaVersion' })

    $obj = $rawBase | ConvertFrom-Json
    $obj.files = $obj.files[0]
    [void]$variants.Add(@{ Name = 'files not an array'; Json = ($obj | ConvertTo-Json -Depth 10); Detail = 'files must be a non-empty array' })

    $obj = $rawBase | ConvertFrom-Json
    $obj.PSObject.Properties.Remove('basedOnSetId')
    [void]$variants.Add(@{ Name = 'missing basedOnSetId'; Json = ($obj | ConvertTo-Json -Depth 10); Detail = 'missing basedOnSetId' })

    $obj = $rawBase | ConvertFrom-Json
    $obj.files[0].name = '..\evil.bin'
    [void]$variants.Add(@{ Name = 'path traversal filename'; Json = ($obj | ConvertTo-Json -Depth 10); Detail = 'not a plain filename' })

    $obj = $rawBase | ConvertFrom-Json
    $first = $obj.files[0]
    $duplicate = [pscustomobject]@{
        name = ([string]$first.name).ToLowerInvariant()
        size = [long]$first.size
        sha256 = [string]$first.sha256
    }
    $obj.files = @($first, $duplicate)
    [void]$variants.Add(@{ Name = 'duplicate case-insensitive names'; Json = ($obj | ConvertTo-Json -Depth 10); Detail = 'duplicate file name' })

    $logCount = 0
    foreach ($v in $variants) {
        Write-TextFile -Path $manifestPath -Text $v.Json
        $snap = Get-ArchiveSnapshot -Archive $ws.Archive
        $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context ('manifest variant ' + $v.Name)
        Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context ('restore untouched ' + $v.Name)
        Assert-Equal $snap (Get-ArchiveSnapshot -Archive $ws.Archive) ('archive unchanged ' + $v.Name)
        Assert-False ([System.IO.File]::Exists($m.StateFile)) ('state not created ' + $v.Name)
        $logCount = $logCount + 1
        $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
        Assert-Equal $logCount $logLines.Count ('violating manifest logged once ' + $v.Name)
        $line = $logLines[$logCount - 1]
        Assert-Contains $line 'operation=Download' ('violating manifest log operation ' + $v.Name)
        Assert-Contains $line 'outcome=refusal' ('violating manifest log outcome ' + $v.Name)
        Assert-Contains $line ('setId=' + $newId) ('violating manifest log set ID ' + $v.Name)
        Assert-Contains $line $expected ('violating manifest log message ' + $v.Name)
        Assert-Contains $line $v.Detail ('violating manifest log technical reason ' + $v.Name)
    }
    Assert-NoStageLeftovers -Machine $m -Context 'invalid manifest schema variants'
}

function Test-DownloadManifestCaseSensitiveFieldsAndBasedOnValidation {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $oldId = '2026-12-23_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $oldId -MachineName 'bestin' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900.001' = 'older valid backup' })
    $newId = '2026-12-23_110000_john'
    $newDir = New-ArchiveSetFixture -Archive $ws.Archive -SetId $newId -MachineName 'john' -CreatedUtc '2026-12-23T11:00:00Z' -Files @{ 'TBK900_10000.001' = 'newer backup with case variants' }
    $manifestPath = Join-Path $newDir 'manifest.json'
    $rawBase = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    $expectedWithSource = 'The newest backup from John is still syncing. Wait for Dropbox to finish, then click Download again.'
    $expectedNoSource = 'The newest backup is still syncing. Wait for Dropbox to finish, then click Download again.'

    $variants = New-Object System.Collections.ArrayList

    [void]$variants.Add(@{
        Name = 'wrong-case setId'
        Detail = 'missing setId'
        ExpectedSetId = ''
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $p = $o.PSObject.Properties['setId']
            $v = $p.Value
            $o.PSObject.Properties.Remove('setId')
            $o | Add-Member -NotePropertyName 'SetId' -NotePropertyValue $v
        }
    })

    [void]$variants.Add(@{
        Name = 'wrong-case files'
        Detail = 'files must be a non-empty array'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $p = $o.PSObject.Properties['files']
            $v = $p.Value
            $o.PSObject.Properties.Remove('files')
            $o | Add-Member -NotePropertyName 'Files' -NotePropertyValue $v
        }
    })

    [void]$variants.Add(@{
        Name = 'wrong-case file size'
        Detail = 'invalid size'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $f = $o.files[0]
            $p = $f.PSObject.Properties['size']
            $v = $p.Value
            $f.PSObject.Properties.Remove('size')
            $f | Add-Member -NotePropertyName 'Size' -NotePropertyValue $v
        }
    })

    [void]$variants.Add(@{
        Name = 'wrong-case schemaVersion'
        Detail = 'missing schemaVersion'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $p = $o.PSObject.Properties['schemaVersion']
            $v = $p.Value
            $o.PSObject.Properties.Remove('schemaVersion')
            $o | Add-Member -NotePropertyName 'SchemaVersion' -NotePropertyValue $v
        }
    })

    [void]$variants.Add(@{
        Name = 'wrong-case machineName'
        Detail = 'missing machineName'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedNoSource
        Mutate = {
            param($o)
            $p = $o.PSObject.Properties['machineName']
            $v = $p.Value
            $o.PSObject.Properties.Remove('machineName')
            $o | Add-Member -NotePropertyName 'MachineName' -NotePropertyValue $v
        }
    })

    [void]$variants.Add(@{
        Name = 'wrong-case basedOnSetId'
        Detail = 'missing basedOnSetId'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $o.PSObject.Properties.Remove('basedOnSetId')
            $o | Add-Member -NotePropertyName 'BasedOnSetId' -NotePropertyValue $null
        }
    })

    [void]$variants.Add(@{
        Name = 'empty basedOnSetId'
        Detail = 'basedOnSetId'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $o.basedOnSetId = ''
        }
    })

    [void]$variants.Add(@{
        Name = 'whitespace basedOnSetId'
        Detail = 'basedOnSetId'
        ExpectedSetId = $newId
        ExpectedMessage = $expectedWithSource
        Mutate = {
            param($o)
            $o.basedOnSetId = '   '
        }
    })

    $logCount = 0
    foreach ($v in $variants) {
        $obj = $rawBase | ConvertFrom-Json
        & $v.Mutate $obj
        Write-TextFile -Path $manifestPath -Text ($obj | ConvertTo-Json -Depth 10)
        $snap = Get-ArchiveSnapshot -Archive $ws.Archive
        $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $v.ExpectedMessage -Context ('manifest variant ' + $v.Name)
        Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context ('restore untouched ' + $v.Name)
        Assert-Equal $snap (Get-ArchiveSnapshot -Archive $ws.Archive) ('archive unchanged ' + $v.Name)
        Assert-False ([System.IO.File]::Exists($m.StateFile)) ('state not created ' + $v.Name)
        $logCount = $logCount + 1
        $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
        Assert-Equal $logCount $logLines.Count ('violating manifest logged once ' + $v.Name)
        $line = $logLines[$logCount - 1]
        Assert-Contains $line 'operation=Download' ('manifest log operation ' + $v.Name)
        Assert-Contains $line 'outcome=refusal' ('manifest log outcome ' + $v.Name)
        Assert-Contains $line ('setId=' + $v.ExpectedSetId + ' |') ('manifest log set ID ' + $v.Name)
        Assert-Contains $line $v.ExpectedMessage ('manifest log message ' + $v.Name)
        Assert-Contains $line $v.Detail ('manifest log technical reason ' + $v.Name)
    }
    Assert-NoStageLeftovers -Machine $m -Context 'manifest case and basedOn validation'
}

function Test-DownloadAcceptsNullAndNonEmptyBasedOnSetId {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $id1 = '2026-12-23_100000_john'
    $content1 = @{ 'TBK900.001' = 'first valid null basedOn set' }
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $id1 -MachineName 'john' -CreatedUtc '2026-12-23T10:00:00Z' -Files $content1)
    $res1 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected1 = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $id1 -CreatedUtc '2026-12-23T10:00:00Z'
    Assert-CleanInvocation -Result $res1 -ExpectedExitCode 0 -ExpectedMessage $expected1 -Context 'null basedOnSetId download'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected $content1 -Context 'null basedOnSetId restore'

    $id2 = '2026-12-23_110000_john'
    $content2 = @{ 'TBK900_10000.001' = 'second valid non-empty basedOn set' }
    $dir2 = New-ArchiveSetFixture -Archive $ws.Archive -SetId $id2 -MachineName 'john' -CreatedUtc '2026-12-23T11:00:00Z' -Files $content2
    $manifest = Read-JsonFile -Path (Join-Path $dir2 'manifest.json')
    $manifest.basedOnSetId = $id1
    Write-TextFile -Path (Join-Path $dir2 'manifest.json') -Text ($manifest | ConvertTo-Json -Depth 10)
    $res2 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected2 = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $id2 -CreatedUtc '2026-12-23T11:00:00Z'
    Assert-CleanInvocation -Result $res2 -ExpectedExitCode 0 -ExpectedMessage $expected2 -Context 'non-empty basedOnSetId download'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected $content2 -Context 'non-empty basedOnSetId restore'
    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $id2 ([string]$state.lastDownloadedSetId) 'non-empty basedOnSetId state set'
    Assert-Equal $id2 ([string]$state.baseline.setId) 'non-empty basedOnSetId state baseline'
    Assert-NoStageLeftovers -Machine $m -Context 'valid basedOnSetId downloads'
}

function Test-StateCaseSensitiveSchemaVersion {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $setId = '2026-12-23_130000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'john' -CreatedUtc '2026-12-23T13:00:00Z' -Files @{ 'TBK900_10000.001' = 'new backup data' })
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'
    $restoreBefore = Get-ArchiveSnapshot -Archive $m.Restore
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive
    $stateText = @'
{
  "SchemaVersion": 1,
  "lastUploadedSetId": null,
  "lastDownloadedSetId": null,
  "baseline": null
}
'@
    Write-TextFile -Path $m.StateFile -Text $stateText
    $stateBefore = [System.IO.File]::ReadAllText($m.StateFile, [System.Text.Encoding]::UTF8)
    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected = 'Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'wrong-case state schemaVersion'
    Assert-Equal $restoreBefore (Get-ArchiveSnapshot -Archive $m.Restore) 'restore untouched after wrong-case state schemaVersion'
    Assert-False ([System.IO.File]::Exists((Join-Path $m.Restore 'TBK900_10000.001'))) 'new set not copied after wrong-case state schemaVersion'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged after wrong-case state schemaVersion'
    Assert-Equal $stateBefore ([System.IO.File]::ReadAllText($m.StateFile, [System.Text.Encoding]::UTF8)) 'state file unchanged after wrong-case state schemaVersion'
    Assert-NoStageLeftovers -Machine $m -Context 'wrong-case state schemaVersion'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'wrong-case state schemaVersion logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'wrong-case state schemaVersion log operation'
    Assert-Contains $logLines[0] 'outcome=failure' 'wrong-case state schemaVersion log outcome'
    Assert-Contains $logLines[0] ('setId=' + $setId) 'wrong-case state schemaVersion log set ID'
    Assert-Contains $logLines[0] $expected 'wrong-case state schemaVersion log message'
    Assert-Contains $logLines[0] 'State read failed' 'wrong-case state schemaVersion log technical reason'
    Assert-Contains $logLines[0] 'Unsupported state schemaVersion' 'wrong-case state schemaVersion log schema detail'
}

function Test-DownloadStagedReVerificationMismatchRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $oldId = '2026-12-23_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $oldId -MachineName 'bestin' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900.001' = 'older valid backup' })
    $newId = '2026-12-23_110000_john'
    $setDir = Join-Path $ws.Archive $newId
    [void][System.IO.Directory]::CreateDirectory($setDir)
    $smallName = 'A_TBK900_10000.001'
    $largeName = 'B_TBK900_10000.002'
    $smallBytes = [System.Text.Encoding]::UTF8.GetBytes('small staged file bytes')
    [System.IO.File]::WriteAllBytes((Join-Path $setDir $smallName), $smallBytes)
    $largeLength = [long]134217728
    Write-ZeroFile -Path (Join-Path $setDir $largeName) -Length $largeLength
    $largeHash = Get-FileSha256 -Path (Join-Path $setDir $largeName)
    $manifest = [ordered]@{
        schemaVersion = 1
        setId = $newId
        machineName = 'john'
        createdUtc = '2026-12-23T11:00:00Z'
        basedOnSetId = $null
        files = @(
            [ordered]@{
                name = $smallName
                size = [long]$smallBytes.Length
                sha256 = Get-Sha256Bytes -Bytes $smallBytes
            },
            [ordered]@{
                name = $largeName
                size = $largeLength
                sha256 = $largeHash
            }
        )
    }
    Write-TextFile -Path (Join-Path $setDir 'manifest.json') -Text ($manifest | ConvertTo-Json -Depth 10)
    Write-TextFile -Path (Join-Path $m.Restore 'existing.txt') -Text 'keep existing restore'

    $watcherPath = Join-Path $ws.Root 'staging-corruptor.ps1'
    $readyPath = Join-Path $ws.Root 'staging-corruptor.ready'
    $donePath = Join-Path $ws.Root 'staging-corruptor.done'
    $watcherLines = @(
        'param([string]$StagingDir, [string]$TargetName, [string]$ReadyFile, [string]$DoneFile)',
        '$ErrorActionPreference = ''Stop''',
        '[System.IO.File]::WriteAllText($ReadyFile, ''ready'')',
        '$target = [System.IO.Path]::Combine($StagingDir, $TargetName)',
        '$deadline = (Get-Date).AddSeconds(30)',
        'while ((Get-Date) -lt $deadline) {',
        '    if ([System.IO.File]::Exists($target)) {',
        '        try {',
        '            $fs = [System.IO.File]::Open($target, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::ReadWrite)',
        '            try {',
        '                $bytes = [System.Text.Encoding]::UTF8.GetBytes(''CORRUPTED_WHILE_STAGING'')',
        '                $fs.SetLength(0)',
        '                $fs.Position = 0',
        '                $fs.Write($bytes, 0, $bytes.Length)',
        '                $fs.Flush()',
        '            } finally { $fs.Dispose() }',
        '            [System.IO.File]::WriteAllText($DoneFile, ''mutated'')',
        '            exit 0',
        '        } catch {',
        '            try { [System.IO.File]::WriteAllText($DoneFile, ''retry'') } catch { }',
        '        }',
        '    }',
        '}',
        '[System.IO.File]::WriteAllText($DoneFile, ''finished'')'
    )
    Write-TextFile -Path $watcherPath -Text ($watcherLines -join "`r`n")

    $stagingDir = Join-Path $m.WorkDir 'restore.new'
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive
    $proc = $null
    $res = $null
    $mutated = $false
    try {
        $proc = Start-ChildPowerShellScript -ScriptPath $watcherPath -Arguments @($stagingDir, $smallName, $readyPath, $donePath)
        Assert-True (Wait-ForFile -Path $readyPath -TimeoutMs 10000) 'staging corruptor ready'
        $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        $mutated = Wait-ForFile -Path $donePath -TimeoutMs 3000
    } finally {
        Stop-ChildProcess -Process $proc
    }

    $expected = 'The newest backup from John is still syncing. Wait for Dropbox to finish, then click Download again.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'staged re-verification mismatch'
    Assert-True $mutated 'staging corruptor ran'
    if ($mutated) {
        Assert-Equal 'mutated' ([System.IO.File]::ReadAllText($donePath)) 'staging corruptor mutated staged copy'
    }
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'existing.txt' = 'keep existing restore' } -Context 'staged mismatch restore untouched'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged staged mismatch'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on staged mismatch'
    Assert-NoStageLeftovers -Machine $m -Context 'staged re-verification mismatch'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'staged mismatch logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'staged mismatch log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'staged mismatch log outcome'
    Assert-Contains $logLines[0] ('setId=' + $newId) 'staged mismatch log set ID'
    Assert-Contains $logLines[0] $expected 'staged mismatch log message'
    Assert-Contains $logLines[0] 'Staged file' 'staged mismatch log technical reason'
    Assert-Contains $logLines[0] $smallName 'staged mismatch log names file'
}

function Test-DownloadRestoreLockedNestedFileRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $setId = '2026-12-23_140000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'john' -CreatedUtc '2026-12-23T14:00:00Z' -Files @{ 'TBK900_10000.001' = 'new backup for nested locked restore test' })
    Write-TextFile -Path (Join-Path $m.Restore 'top.txt') -Text 'top restore file'
    $nestedDir = Join-Path $m.Restore 'nested-folder'
    [void][System.IO.Directory]::CreateDirectory($nestedDir)
    $nestedPath = Join-Path $nestedDir 'old-nested.001'
    Write-TextFile -Path $nestedPath -Text 'nested restore file locked'
    $before = Get-ArchiveSnapshot -Archive $ws.Archive
    $expected = 'Close Tally, then click Download again.'
    $handle = $null
    try {
        $handle = [System.IO.File]::Open($nestedPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'nested locked restore file'
    } finally {
        if ($null -ne $handle) { $handle.Dispose() }
    }
    Assert-Equal 'top restore file' ([System.IO.File]::ReadAllText((Join-Path $m.Restore 'top.txt'))) 'top restore file untouched by nested lock refusal'
    Assert-Equal 'nested restore file locked' ([System.IO.File]::ReadAllText($nestedPath)) 'nested locked restore file untouched'
    Assert-False ([System.IO.File]::Exists((Join-Path $m.Restore 'TBK900_10000.001'))) 'no new file mixed into restore on nested lock'
    Assert-Equal $before (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged nested locked restore'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not created on nested locked restore'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'nested locked restore logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'nested locked restore log operation'
    Assert-Contains $logLines[0] 'outcome=refusal' 'nested locked restore log outcome'
    Assert-Contains $logLines[0] $expected 'nested locked restore log message'
    Assert-Contains $logLines[0] 'Restore file is locked' 'nested locked restore log technical reason'
    Assert-Contains $logLines[0] 'old-nested.001' 'nested locked restore log names file'
    Assert-NoStageLeftovers -Machine $m -Context 'nested locked restore'
}

function Test-DownloadCreatesRestoreOnDemandAbsentAndEmpty {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $id1 = '2026-12-23_100000_john'
    $content1 = @{ 'TBK900.001' = 'first downloaded set' }
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $id1 -MachineName 'john' -CreatedUtc '2026-12-23T10:00:00Z' -Files $content1)
    $id2 = '2026-12-23_110000_john'
    $content2 = @{
        'TBK900_10000.001' = 'second downloaded set main'
        'TBK900_10000.002' = 'second downloaded set extra'
    }

    [System.IO.Directory]::Delete($m.Restore, $true)
    Assert-False ([System.IO.Directory]::Exists($m.Restore)) 'restore absent before first download'
    $snap1 = Get-ArchiveSnapshot -Archive $ws.Archive
    $res1 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected1 = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $id1 -CreatedUtc '2026-12-23T10:00:00Z'
    Assert-CleanInvocation -Result $res1 -ExpectedExitCode 0 -ExpectedMessage $expected1 -Context 'download with absent restore'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected $content1 -Context 'absent restore created on demand'
    Assert-Equal $snap1 (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged absent restore download'
    $state1 = Read-JsonFile -Path $m.StateFile
    Assert-Equal $id1 ([string]$state1.lastDownloadedSetId) 'absent restore state lastDownloadedSetId'
    Assert-NoStageLeftovers -Machine $m -Context 'absent restore download'

    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $id2 -MachineName 'john' -CreatedUtc '2026-12-23T11:00:00Z' -Files $content2)
    [System.IO.Directory]::Delete($m.Restore, $true)
    [void][System.IO.Directory]::CreateDirectory($m.Restore)
    Assert-Equal 0 (@([System.IO.Directory]::GetFileSystemEntries($m.Restore))).Count 'restore empty before second download'
    $snap2 = Get-ArchiveSnapshot -Archive $ws.Archive
    $res2 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected2 = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $id2 -CreatedUtc '2026-12-23T11:00:00Z'
    Assert-CleanInvocation -Result $res2 -ExpectedExitCode 0 -ExpectedMessage $expected2 -Context 'download with empty restore'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected $content2 -Context 'empty restore swapped cleanly'
    Assert-False ([System.IO.File]::Exists((Join-Path $m.Restore 'TBK900.001'))) 'previous set file not mixed into empty restore swap'
    Assert-Equal $snap2 (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged empty restore download'
    $state2 = Read-JsonFile -Path $m.StateFile
    Assert-Equal $id2 ([string]$state2.lastDownloadedSetId) 'empty restore state lastDownloadedSetId'
    Assert-NoStageLeftovers -Machine $m -Context 'empty restore download'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLines.Count 'absent and empty restore downloads logged twice'
    Assert-Contains $logLines[0] 'outcome=success' 'absent restore log success'
    Assert-Contains $logLines[1] 'outcome=success' 'empty restore log success'
    Assert-Contains $logLines[1] ('setId=' + $id2) 'empty restore log set ID'
}

function Test-DownloadSwapRollbackOnStateWriteFailure {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $setId = '2026-12-23_120000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'john' -CreatedUtc '2026-12-23T12:00:00Z' -Files @{ 'TBK900_10000.001' = 'new staged restore content' })
    Write-TextFile -Path (Join-Path $m.Restore 'TBK900_001.001') -Text 'previous restore tally file'
    Write-TextFile -Path (Join-Path $m.Restore 'old-extra.txt') -Text 'previous restore extra'
    $oldSub = Join-Path $m.Restore 'old-sub'
    [void][System.IO.Directory]::CreateDirectory($oldSub)
    Write-TextFile -Path (Join-Path $oldSub 'nested.txt') -Text 'previous nested restore file'
    $restoreBefore = Get-ArchiveSnapshot -Archive $m.Restore
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive

    # A directory at state.json makes the post-swap state write fail deterministically,
    # exercising the rollback of the already-swapped restore folder.
    [void][System.IO.Directory]::CreateDirectory($m.StateFile)

    $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expected = 'Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'state write failure after swap'
    Assert-Equal $restoreBefore (Get-ArchiveSnapshot -Archive $m.Restore) 'previous restore tree restored after state write failure'
    Assert-False ([System.IO.File]::Exists((Join-Path $m.Restore 'TBK900_10000.001'))) 'new set file not left mixed after rollback'
    Assert-True ([System.IO.Directory]::Exists($m.StateFile)) 'state write obstruction still present'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged after rollback'
    Assert-NoStageLeftovers -Machine $m -Context 'state write failure rollback'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'state write rollback logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'state write rollback log operation'
    Assert-Contains $logLines[0] 'outcome=failure' 'state write rollback log outcome'
    Assert-Contains $logLines[0] ('setId=' + $setId) 'state write rollback log set ID'
    Assert-Contains $logLines[0] $expected 'state write rollback log message'
    Assert-Contains $logLines[0] 'State update failed' 'state write rollback log technical reason'
}

function Test-DownloadSwapFailureRollsBackPreviousRestore {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $setId = '2026-12-23_120000_john'
    $largeBytes = New-Object byte[] 16777216
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'john' -CreatedUtc '2026-12-23T12:00:00Z' -Files @{ 'TBK900_10000.001' = $largeBytes })
    Write-TextFile -Path (Join-Path $m.Restore 'TBK900_001.001') -Text 'previous restore tally file'
    Write-TextFile -Path (Join-Path $m.Restore 'old-extra.txt') -Text 'previous restore extra'
    $oldSub = Join-Path $m.Restore 'old-sub'
    [void][System.IO.Directory]::CreateDirectory($oldSub)
    Write-TextFile -Path (Join-Path $oldSub 'nested.txt') -Text 'previous nested restore file'
    $restoreBefore = Get-ArchiveSnapshot -Archive $m.Restore
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive

    $watcherPath = Join-Path $ws.Root 'swap-lock-watcher.ps1'
    $readyPath = Join-Path $ws.Root 'swap-lock-watcher.ready'
    $donePath = Join-Path $ws.Root 'swap-lock-watcher.done'
    $watcherLines = @(
        'param([string]$StagingDir, [string]$WorkDir, [string]$RestoreDir, [string]$ReadyFile, [string]$DoneFile)',
        '$ErrorActionPreference = ''Stop''',
        '$cs = @''',
        'using System;',
        'using System.Runtime.InteropServices;',
        'using Microsoft.Win32.SafeHandles;',
        'public static class TallySwapDirLock {',
        '    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]',
        '    private static extern SafeFileHandle CreateFileW(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);',
        '    public static SafeFileHandle OpenDirectoryReadShareRead(string path) {',
        '        return CreateFileW(path, 0x80000000u, 0x00000001u, IntPtr.Zero, 3u, 0x02000000u, IntPtr.Zero);',
        '    }',
        '}',
        '''@',
        'Add-Type -TypeDefinition $cs',
        '[System.IO.File]::WriteAllText($ReadyFile, ''ready'')',
        '$deadline = (Get-Date).AddSeconds(30)',
        'while (-not [System.IO.Directory]::Exists($StagingDir) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 1 }',
        '$handle = $null',
        '$released = $false',
        'try {',
        '    if ([System.IO.Directory]::Exists($StagingDir)) {',
        '        $handle = [TallySwapDirLock]::OpenDirectoryReadShareRead($StagingDir)',
        '        if ($null -ne $handle -and -not $handle.IsInvalid) {',
        '            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($StagingDir, ''EXTRA_UNLISTED.txt''), ''unexpected staged entry'')',
        '            $sawRollback = $false',
        '            $deadline2 = (Get-Date).AddSeconds(30)',
        '            while ((Get-Date) -lt $deadline2 -and -not $sawRollback) {',
        '                $rollbackDirs = @([System.IO.Directory]::GetDirectories($WorkDir, ''restore-old-*''))',
        '                if ($rollbackDirs.Count -gt 0) { $sawRollback = $true } else { Start-Sleep -Milliseconds 1 }',
        '            }',
        '            if ($sawRollback) {',
        '                $deadline3 = (Get-Date).AddSeconds(30)',
        '                while ((Get-Date) -lt $deadline3 -and -not [System.IO.Directory]::Exists($RestoreDir)) { Start-Sleep -Milliseconds 1 }',
        '                if ([System.IO.Directory]::Exists($RestoreDir)) { $released = $true }',
        '            }',
        '        }',
        '    }',
        '} finally {',
        '    if ($null -ne $handle) { try { $handle.Dispose() } catch { } }',
        '}',
        'if ($released) { [System.IO.File]::WriteAllText($DoneFile, ''released'') } else { [System.IO.File]::WriteAllText($DoneFile, ''finished'') }'
    )
    Write-TextFile -Path $watcherPath -Text ($watcherLines -join "`r`n")

    $proc = $null
    $res = $null
    try {
        $proc = Start-ChildPowerShellScript -ScriptPath $watcherPath -Arguments @((Join-Path $m.WorkDir 'restore.new'), $m.WorkDir, $m.Restore, $readyPath, $donePath)
        Assert-True (Wait-ForFile -Path $readyPath -TimeoutMs 10000) 'swap lock watcher ready'
        $res = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        [void](Wait-ForFile -Path $donePath -TimeoutMs 5000)
    } finally {
        Stop-ChildProcess -Process $proc
    }

    $expected = 'Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'swap failure rollback'
    Assert-True ([System.IO.File]::Exists($donePath)) 'swap lock watcher wrote result'
    if ([System.IO.File]::Exists($donePath)) {
        Assert-Equal 'released' ([System.IO.File]::ReadAllText($donePath)) 'swap lock watcher engaged during swap and released after failed swap'
    }
    Assert-Equal $restoreBefore (Get-ArchiveSnapshot -Archive $m.Restore) 'previous restore tree restored after swap failure'
    Assert-False ([System.IO.File]::Exists((Join-Path $m.Restore 'TBK900_10000.001'))) 'new set file not left mixed after swap failure rollback'
    Assert-False ([System.IO.File]::Exists((Join-Path $m.Restore 'EXTRA_UNLISTED.txt'))) 'staged extra file not left in restore after rollback'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'archive unchanged after swap failure'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'state not written after swap failure'
    Assert-NoStageLeftovers -Machine $m -Context 'swap failure rollback'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'swap failure rollback logged once'
    Assert-Contains $logLines[0] 'operation=Download' 'swap failure rollback log operation'
    Assert-Contains $logLines[0] 'outcome=failure' 'swap failure rollback log outcome'
    Assert-Contains $logLines[0] ('setId=' + $setId) 'swap failure rollback log set ID'
    Assert-Contains $logLines[0] $expected 'swap failure rollback log message'
    Assert-Contains $logLines[0] 'Restore swap failed' 'swap failure rollback log technical reason'
    Assert-Contains $logLines[0] 'Could not rename staged restore folder into place' 'swap failure rollback log rename detail'
    Assert-Contains $logLines[0] 'final restore folder verification failed after copy' 'swap failure rollback log verification detail'
}

function Test-EmptyOutboxRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    Assert-Equal 0 (@([System.IO.Directory]::GetFileSystemEntries($m.Outbox))).Count 'outbox starts empty'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expected = 'No Tally backup found. Run Tally Backup first, then click Upload again.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'empty outbox'
    Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'empty outbox creates no archive set'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'empty outbox does not create state'
    Assert-NoStageLeftovers -Machine $m -Context 'empty outbox'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'empty outbox refusal logged once'
    Assert-Contains $logLines[0] 'outcome=refusal' 'empty outbox log outcome'
    Assert-Contains $logLines[0] $expected 'empty outbox log message'
}

function Test-SourceChangeDuringCopyRefusal {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $sourcePath = Join-Path $m.Outbox 'TBK900_10000.001'
    Write-ZeroFile -Path $sourcePath -Length 67108864
    $otherPath = Join-Path $m.Outbox 'TBK900_10000.002'
    Write-TextFile -Path $otherPath -Text 'other backup must remain untouched'

    $watcherPath = Join-Path $ws.Root 'source-mutator.ps1'
    $readyPath = Join-Path $ws.Root 'source-mutator.ready'
    $donePath = Join-Path $ws.Root 'source-mutator.done'
    $watcherLines = @(
        'param([string]$WorkDir, [string]$SourcePath, [string]$ReadyFile, [string]$DoneFile)',
        '$ErrorActionPreference = ''Stop''',
        '[System.IO.File]::WriteAllText($ReadyFile, ''ready'')',
        '$deadline = (Get-Date).AddSeconds(30)',
        '$found = $false',
        'while ((Get-Date) -lt $deadline -and -not $found) {',
        '    if ([System.IO.Directory]::Exists($WorkDir)) {',
        '        try { $dirs = [System.IO.Directory]::GetDirectories($WorkDir, ''stage-*'') } catch { $dirs = @() }',
        '        foreach ($d in $dirs) {',
        '            if ([System.IO.File]::Exists([System.IO.Path]::Combine($d, ''TBK900_10000.001''))) { $found = $true; break }',
        '        }',
        '    }',
        '    if (-not $found) { Start-Sleep -Milliseconds 1 }',
        '}',
        'if ($found) {',
        '    $deadline2 = (Get-Date).AddSeconds(10)',
        '    while ((Get-Date) -lt $deadline2) {',
        '        try {',
        '            $fs = [System.IO.File]::Open($SourcePath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)',
        '            try {',
        '                $bytes = [System.Text.Encoding]::UTF8.GetBytes(''MUTATED_DURING_COPY'')',
        '                $fs.Write($bytes, 0, $bytes.Length)',
        '                $fs.Flush()',
        '            } finally { $fs.Dispose() }',
        '            [System.IO.File]::WriteAllText($DoneFile, ''done'')',
        '            exit 0',
        '        } catch {',
        '            try { [System.IO.File]::WriteAllText($DoneFile, ''retry'') } catch { }',
        '            Start-Sleep -Milliseconds 5',
        '        }',
        '    }',
        '}',
        '[System.IO.File]::WriteAllText($DoneFile, ''finished'')'
    )
    Write-TextFile -Path $watcherPath -Text ($watcherLines -join "`r`n")

    $proc = $null
    $res = $null
    try {
        $proc = Start-ChildPowerShellScript -ScriptPath $watcherPath -Arguments @($m.WorkDir, $sourcePath, $readyPath, $donePath)
        Assert-True (Wait-ForFile -Path $readyPath -TimeoutMs 10000) 'source mutator ready'
        $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    } finally {
        Stop-ChildProcess -Process $proc
    }

    $expected = 'The backup file is still being written or open. Close Tally and try Upload again.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'source changed during copy'
    Assert-True (Wait-ForFile -Path $donePath -TimeoutMs 3000) 'source mutator modified source during upload'
    Assert-True ([System.IO.File]::Exists($sourcePath)) 'mutated backup remains in outbox'
    $sourceLength = (New-Object System.IO.FileInfo($sourcePath)).Length
    Assert-True ($sourceLength -gt 67108864) 'source file grew during upload'
    Assert-True ([System.IO.File]::Exists($otherPath)) 'other outbox backup remains'
    Assert-Equal 'other backup must remain untouched' ([System.IO.File]::ReadAllText($otherPath)) 'other outbox backup content unchanged'
    Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'changed source creates no archive set'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'changed source does not create state'
    Assert-NoStageLeftovers -Machine $m -Context 'source changed during copy'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'source change refusal logged once'
    Assert-Contains $logLines[0] 'outcome=refusal' 'source change log outcome'
    Assert-Contains $logLines[0] $expected 'source change log message'
}

function Test-SameSecondSetIdCollisionSuffix {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $bytes = [System.Text.Encoding]::UTF8.GetBytes('collision backup bytes')
    [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox 'TBK900_10000.001'), $bytes)

    $now = Get-Date
    $seeded = @{}
    for ($offset = -5; $offset -le 45; $offset++) {
        $t = $now.AddSeconds($offset)
        $stamp = $t.ToString('yyyy-MM-dd_HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
        $baseId = $stamp + '_bestin'
        $created = $t.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
        $dir = New-ArchiveSetFixture -Archive $ws.Archive -SetId $baseId -MachineName 'bestin' -CreatedUtc $created -Files @{ 'TBK900.001' = ('seeded ' + $baseId) }
        $seeded[$baseId] = @{
            Manifest = [System.IO.File]::ReadAllText((Join-Path $dir 'manifest.json'), [System.Text.Encoding]::UTF8)
            FileHash = Get-FileSha256 -Path (Join-Path $dir 'TBK900.001')
        }
    }

    $beforeNames = @{}
    $beforeDirs = Get-ArchiveSetDirs -Archive $ws.Archive
    foreach ($d in $beforeDirs) {
        $beforeNames[[System.IO.Path]::GetFileName($d).ToLowerInvariant()] = $true
    }

    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res.ExitCode 'collision upload exit code'
    Assert-Equal '' $res.StdErrTrim 'collision upload stderr empty'

    $afterDirs = Get-ArchiveSetDirs -Archive $ws.Archive
    $newDirs = @()
    foreach ($d in $afterDirs) {
        $name = [System.IO.Path]::GetFileName($d)
        if (-not $beforeNames.ContainsKey($name.ToLowerInvariant())) { $newDirs += $d }
    }
    Assert-Equal 1 $newDirs.Count 'collision upload creates exactly one new set'
    if ($newDirs.Count -gt 0) {
        $newDir = $newDirs[0]
        $newId = [System.IO.Path]::GetFileName($newDir)
        $expectedMessage = 'Uploaded backup from Bestin: ' + $newId + '. Dropbox is syncing to the other PC.'
        Assert-Equal $expectedMessage $res.StdOutTrim 'collision upload stdout message'
        Assert-Match $newId '^\d{4}-\d{2}-\d{2}_\d{6}_bestin_2$' 'collision new set ID has _2 suffix'
        $baseId = $newId.Substring(0, $newId.Length - 2)
        Assert-True ($seeded.ContainsKey($baseId)) 'collision base set ID folder existed before upload'
        $manifest = Read-JsonFile -Path (Join-Path $newDir 'manifest.json')
        Assert-Equal $newId ([string]$manifest.setId) 'suffixed manifest setId matches folder'
        Assert-Equal 'bestin' ([string]$manifest.machineName) 'suffixed manifest machineName'
        $files = @($manifest.files)
        Assert-Equal 1 $files.Count 'suffixed manifest file count'
        Assert-Equal 'TBK900_10000.001' ([string]$files[0].name) 'suffixed manifest file name'
        Assert-Equal (Get-Sha256Bytes -Bytes $bytes) ([string]$files[0].sha256) 'suffixed manifest file hash'
        Assert-Equal (Get-Sha256Bytes -Bytes $bytes) (Get-FileSha256 -Path (Join-Path $newDir 'TBK900_10000.001')) 'suffixed published file content'
        Assert-False ([System.IO.File]::Exists((Join-Path $m.Outbox 'TBK900_10000.001'))) 'collision outbox file removed'
        $state = Read-JsonFile -Path $m.StateFile
        Assert-Equal $newId ([string]$state.lastUploadedSetId) 'collision state lastUploadedSetId matches suffixed ID'
        Assert-Equal $newId ([string]$state.baseline.setId) 'collision state baseline setId matches suffixed ID'
        $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
        Assert-Equal 1 $logLines.Count 'collision upload logged once'
        Assert-Contains $logLines[0] ('setId=' + $newId) 'collision log set ID matches suffixed ID'
        Assert-Contains $logLines[0] 'outcome=success' 'collision log outcome success'
        Assert-NoStageLeftovers -Machine $m -Context 'set ID collision'
    }

    foreach ($baseId in $seeded.Keys) {
        $existingDir = Join-Path $ws.Archive $baseId
        Assert-True ([System.IO.Directory]::Exists($existingDir)) ('existing archive set retained ' + $baseId)
        Assert-Equal $seeded[$baseId]['Manifest'] ([System.IO.File]::ReadAllText((Join-Path $existingDir 'manifest.json'), [System.Text.Encoding]::UTF8)) ('existing archive manifest untouched ' + $baseId)
        Assert-Equal $seeded[$baseId]['FileHash'] (Get-FileSha256 -Path (Join-Path $existingDir 'TBK900.001')) ('existing archive file untouched ' + $baseId)
    }
}

function Test-DestinationVerificationFailureRollback {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900.001') -Text 'first valid backup'
    $firstRes = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $firstRes.ExitCode 'first upload before verification failure exit code'
    $firstSets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $firstSets.Count 'first upload creates one set'
    $firstSetId = [System.IO.Path]::GetFileName($firstSets[0])
    $stateBefore = [System.IO.File]::ReadAllText($m.StateFile, [System.Text.Encoding]::UTF8)
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive

    $largePath = Join-Path $m.Outbox 'TBK900_10000.001'
    Write-ZeroFile -Path $largePath -Length 67108864
    $targetPath = Join-Path $m.Outbox 'TBK900_10000.002'
    Write-TextFile -Path $targetPath -Text 'target file deleted after publish'
    $targetHash = Get-FileSha256 -Path $targetPath

    $watcherPath = Join-Path $ws.Root 'archive-corruptor.ps1'
    $readyPath = Join-Path $ws.Root 'archive-corruptor.ready'
    $donePath = Join-Path $ws.Root 'archive-corruptor.done'
    $watcherLines = @(
        'param([string]$Archive, [string]$TargetName, [string]$ReadyFile, [string]$DoneFile)',
        '$ErrorActionPreference = ''Stop''',
        '$baseline = @{}',
        'if ([System.IO.Directory]::Exists($Archive)) {',
        '    foreach ($d in [System.IO.Directory]::GetDirectories($Archive)) { $baseline[$d.ToLowerInvariant()] = $true }',
        '}',
        '[System.IO.File]::WriteAllText($ReadyFile, ''ready'')',
        '$deadline = (Get-Date).AddSeconds(30)',
        'while ((Get-Date) -lt $deadline) {',
        '    $newDir = $null',
        '    try {',
        '        foreach ($d in [System.IO.Directory]::GetDirectories($Archive)) {',
        '            if (-not $baseline.ContainsKey($d.ToLowerInvariant())) { $newDir = $d; break }',
        '        }',
        '    } catch { }',
        '    if ($null -ne $newDir) {',
        '        $target = [System.IO.Path]::Combine($newDir, $TargetName)',
        '        $deadline2 = (Get-Date).AddSeconds(10)',
        '        while ((Get-Date) -lt $deadline2) {',
        '            try {',
        '                if ([System.IO.File]::Exists($target)) {',
        '                    [System.IO.File]::Delete($target)',
        '                    [System.IO.File]::WriteAllText($DoneFile, ''deleted'')',
        '                    exit 0',
        '                }',
        '            } catch { }',
        '            if (-not [System.IO.Directory]::Exists($newDir)) { break }',
        '            Start-Sleep -Milliseconds 1',
        '        }',
        '        break',
        '    }',
        '    Start-Sleep -Milliseconds 1',
        '}',
        '[System.IO.File]::WriteAllText($DoneFile, ''finished'')'
    )
    Write-TextFile -Path $watcherPath -Text ($watcherLines -join "`r`n")

    $proc = $null
    $res = $null
    try {
        $proc = Start-ChildPowerShellScript -ScriptPath $watcherPath -Arguments @($ws.Archive, 'TBK900_10000.002', $readyPath, $donePath)
        Assert-True (Wait-ForFile -Path $readyPath -TimeoutMs 10000) 'archive corruptor ready'
        $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    } finally {
        Stop-ChildProcess -Process $proc
    }

    $expected = 'Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'destination verification failure'
    Assert-True (Wait-ForFile -Path $donePath -TimeoutMs 3000) 'archive corruptor deleted newly published file'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'failed verification removes only new set and keeps existing archive'
    Assert-Equal 1 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'archive still has only the first set'
    Assert-True ([System.IO.Directory]::Exists((Join-Path $ws.Archive $firstSetId))) 'first archive set remains'
    Assert-Equal $stateBefore ([System.IO.File]::ReadAllText($m.StateFile, [System.Text.Encoding]::UTF8)) 'state unchanged after verification failure'
    Assert-True ([System.IO.File]::Exists($largePath)) 'large outbox file remains after verification failure'
    Assert-Equal ([long]67108864) ([long](New-Object System.IO.FileInfo($largePath)).Length) 'large outbox file size unchanged'
    Assert-True ([System.IO.File]::Exists($targetPath)) 'target outbox file remains after verification failure'
    Assert-Equal $targetHash (Get-FileSha256 -Path $targetPath) 'target outbox file content unchanged'
    Assert-NoStageLeftovers -Machine $m -Context 'destination verification failure'
    $archiveParent = [System.IO.Path]::GetDirectoryName($ws.Archive.TrimEnd([char[]]@('\', '/')))
    $tempLeftovers = @([System.IO.Directory]::GetDirectories($archiveParent, '.tallysync-publish-*'))
    Assert-Equal 0 $tempLeftovers.Count 'no temporary publish sibling remains'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLines.Count 'verification failure logged after first success'
    Assert-Contains $logLines[1] 'outcome=failure' 'verification failure log outcome'
    Assert-Contains $logLines[1] $expected 'verification failure log message'
    Assert-Contains $logLines[1] 'Destination verification failed' 'verification failure log technical detail'
    Assert-Contains $logLines[1] 'TBK900_10000.002' 'verification failure log names corrupted file'
}

function Test-OutboxCleanupFailureWarning {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $backupPath = Join-Path $m.Outbox 'TBK900_10000.001'
    $bytes = [System.Text.Encoding]::UTF8.GetBytes('read-only uploaded backup bytes')
    [System.IO.File]::WriteAllBytes($backupPath, $bytes)
    [System.IO.File]::SetAttributes($backupPath, [System.IO.FileAttributes]::ReadOnly)
    $unrelatedPath = Join-Path $m.Outbox 'notes.txt'
    Write-TextFile -Path $unrelatedPath -Text 'unrelated file stays'

    try {
        $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
        $expected = 'Backup uploaded, but old files could not be removed from the outbox. Check C:\TallySync\outbox before the next Tally Backup. See C:\TallySync\logs\sync.log.'
        Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'outbox cleanup failure'

        $sets = Get-ArchiveSetDirs -Archive $ws.Archive
        Assert-Equal 1 $sets.Count 'cleanup failure still publishes one archive set'
        if ($sets.Count -gt 0) {
            $setDir = $sets[0]
            $setId = [System.IO.Path]::GetFileName($setDir)
            $manifest = Read-JsonFile -Path (Join-Path $setDir 'manifest.json')
            Assert-Equal $setId ([string]$manifest.setId) 'cleanup failure manifest setId matches folder'
            Assert-True ([System.IO.File]::Exists((Join-Path $setDir 'TBK900_10000.001'))) 'cleanup failure published file exists'
            Assert-Equal (Get-Sha256Bytes -Bytes $bytes) (Get-FileSha256 -Path (Join-Path $setDir 'TBK900_10000.001')) 'cleanup failure published file content intact'

            $state = Read-JsonFile -Path $m.StateFile
            Assert-Equal $setId ([string]$state.lastUploadedSetId) 'cleanup failure state lastUploadedSetId committed'
            Assert-Equal $setId ([string]$state.baseline.setId) 'cleanup failure state baseline setId committed'
            Assert-Equal ([string]$manifest.createdUtc) ([string]$state.baseline.createdUtc) 'cleanup failure state baseline createdUtc committed'
            Assert-Match ([string]$state.baseline.contentFingerprint) '^[0-9a-f]{64}$' 'cleanup failure state fingerprint committed'
        }

        Assert-True ([System.IO.File]::Exists($backupPath)) 'read-only uploaded outbox file remains'
        Assert-Equal (Get-Sha256Bytes -Bytes $bytes) (Get-FileSha256 -Path $backupPath) 'read-only outbox file content unchanged'
        Assert-True ([System.IO.File]::Exists($unrelatedPath)) 'unrelated outbox file remains after cleanup failure'
        Assert-Equal 'unrelated file stays' ([System.IO.File]::ReadAllText($unrelatedPath)) 'unrelated outbox content unchanged after cleanup failure'
        Assert-NoStageLeftovers -Machine $m -Context 'outbox cleanup failure'

        $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
        Assert-Equal 1 $logLines.Count 'cleanup failure logged once'
        Assert-Contains $logLines[0] 'outcome=failure' 'cleanup failure log outcome'
        Assert-Contains $logLines[0] $expected 'cleanup failure log warning message'
        Assert-Contains $logLines[0] 'Outbox cleanup failed' 'cleanup failure log detail'
        Assert-Contains $logLines[0] 'TBK900_10000.001' 'cleanup failure log names offending file'
    } finally {
        if ([System.IO.File]::Exists($backupPath)) {
            try { [System.IO.File]::SetAttributes($backupPath, [System.IO.FileAttributes]::Normal) } catch { }
        }
    }
}

function Test-UploadGuardRefusesStaleUploadFromOtherPc {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $baselineId = '2020-01-01_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $baselineId -MachineName 'bestin' -CreatedUtc '2020-01-01T10:00:00Z' -Files @{ 'TBK900_10000.001' = 'bestin older baseline bytes' })
    $down = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $down.ExitCode 'stale guard setup download exit code'

    $newerId = '2020-01-01_110000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $newerId -MachineName 'john' -CreatedUtc '2020-01-01T11:00:00Z' -Files @{ 'TBK900_10000.001' = 'john newer different bytes' })
    $malformed = Join-Path $ws.Archive 'zzzz-9999-12-31_bad_manifest'
    [void][System.IO.Directory]::CreateDirectory($malformed)
    Write-TextFile -Path (Join-Path $malformed 'manifest.json') -Text '{ not valid json'

    $outboxPath = Join-Path $m.Outbox 'TBK900_10000.001'
    $outboxBytes = [System.Text.Encoding]::UTF8.GetBytes('bestin stale local backup bytes')
    [System.IO.File]::WriteAllBytes($outboxPath, $outboxBytes)
    $unrelatedPath = Join-Path $m.Outbox 'notes.txt'
    Write-TextFile -Path $unrelatedPath -Text 'unrelated outbox file stays'
    $stateBefore = [System.IO.File]::ReadAllText($m.StateFile, [System.Text.Encoding]::UTF8)
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive
    if ([System.IO.Directory]::Exists($m.WorkDir)) { [System.IO.Directory]::Delete($m.WorkDir, $true) }

    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expected = 'John has a newer backup. Click Download, restore it in Tally, then upload again.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'stale upload refusal'
    Assert-False ([System.IO.Directory]::Exists($m.WorkDir)) 'stale refusal creates no work folder'
    Assert-True ([System.IO.File]::Exists($outboxPath)) 'stale refusal leaves outbox backup untouched'
    Assert-Equal (Get-Sha256Bytes -Bytes $outboxBytes) (Get-FileSha256 -Path $outboxPath) 'stale refusal outbox backup bytes unchanged'
    Assert-True ([System.IO.File]::Exists($unrelatedPath)) 'stale refusal leaves unrelated outbox file'
    Assert-Equal 'unrelated outbox file stays' ([System.IO.File]::ReadAllText($unrelatedPath)) 'unrelated outbox file content unchanged'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'stale refusal archive unchanged'
    Assert-Equal $stateBefore ([System.IO.File]::ReadAllText($m.StateFile, [System.Text.Encoding]::UTF8)) 'stale refusal state unchanged'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLines.Count 'stale refusal logged after setup download'
    $line = $logLines[1]
    Assert-Contains $line 'machine=bestin' 'stale refusal log machine'
    Assert-Contains $line 'operation=Upload' 'stale refusal log operation'
    Assert-Contains $line 'outcome=refusal' 'stale refusal log outcome'
    Assert-Contains $line ('setId=' + $newerId) 'stale refusal log newest set ID'
    Assert-Contains $line $expected 'stale refusal log message'
    Assert-Contains $line $newerId 'stale refusal log technical detail newest set ID'
    Assert-Contains $line 'fingerprint' 'stale refusal log technical detail fingerprint'
    Assert-Contains $line 'baseline' 'stale refusal log technical detail baseline'
    Assert-NoStageLeftovers -Machine $m -Context 'stale refusal'
}

function Test-UploadGuardRefusesWithoutBaseline {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $otherId = '2020-01-02_100000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $otherId -MachineName 'john' -CreatedUtc '2020-01-02T10:00:00Z' -Files @{ 'TBK900_10000.001' = 'john existing newer work' })
    $outboxPath = Join-Path $m.Outbox 'TBK900_10000.001'
    Write-TextFile -Path $outboxPath -Text 'bestin stale old backup'
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive
    if ([System.IO.Directory]::Exists($m.WorkDir)) { [System.IO.Directory]::Delete($m.WorkDir, $true) }

    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expected = 'John has a newer backup. Click Download, restore it in Tally, then upload again.'
    Assert-CleanInvocation -Result $res -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'stale refusal without baseline'
    Assert-True ([System.IO.File]::Exists($outboxPath)) 'baseline-absent refusal leaves outbox untouched'
    Assert-Equal 'bestin stale old backup' ([System.IO.File]::ReadAllText($outboxPath)) 'baseline-absent refusal outbox content unchanged'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'baseline-absent refusal archive unchanged'
    Assert-False ([System.IO.File]::Exists($m.StateFile)) 'baseline-absent refusal does not create state'
    Assert-False ([System.IO.Directory]::Exists($m.WorkDir)) 'baseline-absent refusal creates no work folder'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 1 $logLines.Count 'baseline-absent refusal logged once'
    Assert-Contains $logLines[0] 'outcome=refusal' 'baseline-absent refusal log outcome'
    Assert-Contains $logLines[0] ('setId=' + $otherId) 'baseline-absent refusal log set ID'
    Assert-Contains $logLines[0] $expected 'baseline-absent refusal log message'
    Assert-Contains $logLines[0] 'baseline is absent' 'baseline-absent refusal log technical detail'
}

function Test-UploadGuardAllowsWhenNoArchiveSets {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900.001') -Text 'first ever upload bytes'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res.ExitCode 'no-archive-sets allow exit code'
    Assert-Equal '' $res.StdErrTrim 'no-archive-sets allow stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets.Count 'no-archive-sets allow publishes one set'
    $setId = [System.IO.Path]::GetFileName($sets[0])
    $expected = 'Uploaded backup from Bestin: ' + $setId + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expected $res.StdOutTrim 'no-archive-sets allow message'
    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $setId ([string]$state.baseline.setId) 'no-archive-sets allow baseline set'
    Assert-NoStageLeftovers -Machine $m -Context 'no archive sets allow'
}

function Test-UploadGuardIgnoresMalformedManifestFolders {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $badJsonDir = Join-Path $ws.Archive 'zzzz_bad_json'
    [void][System.IO.Directory]::CreateDirectory($badJsonDir)
    Write-TextFile -Path (Join-Path $badJsonDir 'manifest.json') -Text '{ this is not valid json'
    $badManifestContent = [System.IO.File]::ReadAllText((Join-Path $badJsonDir 'manifest.json'))
    $dirManifestDir = Join-Path $ws.Archive 'aaaa_manifest_is_folder'
    [void][System.IO.Directory]::CreateDirectory((Join-Path $dirManifestDir 'manifest.json'))
    $emptyDir = Join-Path $ws.Archive '0000_empty_unpublished'
    [void][System.IO.Directory]::CreateDirectory($emptyDir)
    Write-TextFile -Path (Join-Path $emptyDir 'TBK900.001') -Text 'unpublished partial bytes'

    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900.001') -Text 'upload ignoring malformed manifests'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res.ExitCode 'malformed manifest ignored upload exit code'
    Assert-Equal '' $res.StdErrTrim 'malformed manifest ignored stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 4 $sets.Count 'malformed folders plus new published set exist'
    $newSetDir = $null
    foreach ($d in $sets) {
        $name = [System.IO.Path]::GetFileName($d)
        if ($name -ne 'zzzz_bad_json' -and $name -ne 'aaaa_manifest_is_folder' -and $name -ne '0000_empty_unpublished') { $newSetDir = $d }
    }
    Assert-True ($null -ne $newSetDir) 'new set folder created despite malformed manifests'
    if ($null -ne $newSetDir) {
        $newSetId = [System.IO.Path]::GetFileName($newSetDir)
        $expected = 'Uploaded backup from Bestin: ' + $newSetId + '. Dropbox is syncing to the other PC.'
        Assert-Equal $expected $res.StdOutTrim 'malformed manifest ignored upload message'
        Assert-Equal $newSetId ([string](Read-JsonFile -Path $m.StateFile).baseline.setId) 'malformed manifest ignored baseline updated'
    }
    Assert-Equal $badManifestContent ([System.IO.File]::ReadAllText((Join-Path $badJsonDir 'manifest.json'))) 'bad manifest untouched'
    Assert-True ([System.IO.Directory]::Exists((Join-Path $dirManifestDir 'manifest.json'))) 'manifest folder entry untouched'
    Assert-Equal 'unpublished partial bytes' ([System.IO.File]::ReadAllText((Join-Path $emptyDir 'TBK900.001'))) 'unpublished folder untouched'
    Assert-NoStageLeftovers -Machine $m -Context 'malformed manifests ignored'
}

function Test-UploadGuardAllowsOwnNewestSet {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $baselineId = '2020-01-03_100000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $baselineId -MachineName 'john' -CreatedUtc '2020-01-03T10:00:00Z' -Files @{ 'TBK900_10000.001' = 'john baseline bytes' })
    $down = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $down.ExitCode 'own-newest setup download exit code'

    $ownNewerId = '2020-01-03_110000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $ownNewerId -MachineName 'bestin' -CreatedUtc '2020-01-03T11:00:00Z' -Files @{ 'TBK900_10000.001' = 'bestin newer different bytes' })
    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900_10000.001') -Text 'bestin upload after own newer set'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res.ExitCode 'own newest set allow exit code'
    Assert-Equal '' $res.StdErrTrim 'own newest set allow stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 3 $sets.Count 'own newest set allow publishes third set'
    $state = Read-JsonFile -Path $m.StateFile
    $newId = [string]$state.lastUploadedSetId
    $expected = 'Uploaded backup from Bestin: ' + $newId + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expected $res.StdOutTrim 'own newest set allow message'
    Assert-True ([System.IO.Directory]::Exists((Join-Path $ws.Archive $newId))) 'own newest set published folder exists'
    Assert-Equal 'bestin' ([string]$state.baseline.machineName) 'own newest set baseline machine bestin'
    Assert-NoStageLeftovers -Machine $m -Context 'own newest set allow'
}

function Test-UploadGuardAllowsNewestNotNewerThanBaseline {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $baselineId = '2020-01-04_120000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $baselineId -MachineName 'john' -CreatedUtc '2020-01-04T12:00:00Z' -Files @{ 'TBK900_10000.001' = 'john baseline content for tie' })
    $down = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $down.ExitCode 'not-newer setup download exit code'

    $sameTimeNewerId = '2020-01-04_120000_zjohn'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $sameTimeNewerId -MachineName 'john' -CreatedUtc '2020-01-04T12:00:00Z' -Files @{ 'TBK900_10000.001' = 'john same-time different content' })
    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900_10000.001') -Text 'bestin upload when newest not newer than baseline'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res.ExitCode 'not-newer-than-baseline allow exit code'
    Assert-Equal '' $res.StdErrTrim 'not-newer-than-baseline allow stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 3 $sets.Count 'not-newer-than-baseline allow publishes third set'
    $state = Read-JsonFile -Path $m.StateFile
    $newId = [string]$state.lastUploadedSetId
    $expected = 'Uploaded backup from Bestin: ' + $newId + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expected $res.StdOutTrim 'not-newer-than-baseline allow message'
    Assert-NoStageLeftovers -Machine $m -Context 'newest not newer than baseline allow'
}

function Test-UploadGuardAllowsEqualFingerprintFromOtherPc {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $baselineId = '2020-01-05_100000_john'
    $contents = @{
        'TBK900_10000.001' = 'identical content across times'
        'TBK900.001' = 'second identical file'
    }
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $baselineId -MachineName 'john' -CreatedUtc '2020-01-05T10:00:00Z' -Files $contents)
    $down = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $down.ExitCode 'equal-fingerprint setup download exit code'
    $stateDownloaded = Read-JsonFile -Path $m.StateFile
    $baselineFp = [string]$stateDownloaded.baseline.contentFingerprint
    Assert-Match $baselineFp '^[0-9a-f]{64}$' 'equal-fingerprint baseline fingerprint format'
    $stateDownloaded.baseline.contentFingerprint = $baselineFp.ToUpperInvariant()
    Write-TextFile -Path $m.StateFile -Text ($stateDownloaded | ConvertTo-Json -Depth 10)

    $newerId = '2020-01-05_110000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $newerId -MachineName 'john' -CreatedUtc '2020-01-05T11:00:00Z' -Files $contents -UppercaseHash)
    Write-TextFile -Path (Join-Path $m.Outbox 'TBK900_10000.001') -Text 'bestin local content after equal fingerprint other pc'
    $res = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res.ExitCode 'equal-fingerprint allow exit code'
    Assert-Equal '' $res.StdErrTrim 'equal-fingerprint allow stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 3 $sets.Count 'equal-fingerprint allow publishes third set'
    $state = Read-JsonFile -Path $m.StateFile
    $newId = [string]$state.lastUploadedSetId
    $expected = 'Uploaded backup from Bestin: ' + $newId + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expected $res.StdOutTrim 'equal-fingerprint allow message'
    Assert-Match ([string]$state.baseline.contentFingerprint) '^[0-9a-f]{64}$' 'equal-fingerprint new baseline fingerprint lowercase'
    Assert-NoStageLeftovers -Machine $m -Context 'equal fingerprint allow'
}

function Test-BaselineUpdatesPersistAcrossProcesses {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $bytes1 = [System.Text.Encoding]::UTF8.GetBytes('bestin upload baseline bytes')
    [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox 'TBK900.001'), $bytes1)
    $res1 = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res1.ExitCode 'baseline persistence first upload exit code'
    $state1 = Read-JsonFile -Path $m.StateFile
    $uploadedId1 = [string]$state1.lastUploadedSetId
    $manifest1 = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $uploadedId1) 'manifest.json')
    Assert-Equal $uploadedId1 ([string]$state1.baseline.setId) 'baseline after upload setId'
    Assert-Equal 'bestin' ([string]$state1.baseline.machineName) 'baseline after upload machineName'
    Assert-Equal ([string]$manifest1.createdUtc) ([string]$state1.baseline.createdUtc) 'baseline after upload createdUtc'
    $fp1 = [string]$state1.baseline.contentFingerprint
    Assert-Match $fp1 '^[0-9a-f]{64}$' 'baseline after upload fingerprint format'
    Assert-Equal $null $state1.lastDownloadedSetId 'baseline after upload lastDownloaded null'

    $futureUtc = [DateTime]::UtcNow.AddHours(1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
    $johnId = 'future-john-set-relative'
    $johnBytes = [System.Text.Encoding]::UTF8.GetBytes('john newer content downloaded as baseline')
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $johnId -MachineName 'john' -CreatedUtc $futureUtc -Files @{ 'TBK900_10000.001' = $johnBytes })
    $res2 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expectedDownload = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $johnId -CreatedUtc $futureUtc
    Assert-CleanInvocation -Result $res2 -ExpectedExitCode 0 -ExpectedMessage $expectedDownload -Context 'baseline persistence download'
    $state2 = Read-JsonFile -Path $m.StateFile
    Assert-Equal $uploadedId1 ([string]$state2.lastUploadedSetId) 'download preserves lastUploadedSetId'
    Assert-Equal $johnId ([string]$state2.lastDownloadedSetId) 'download updates lastDownloadedSetId'
    Assert-Equal $johnId ([string]$state2.baseline.setId) 'download replaces baseline setId'
    Assert-Equal 'john' ([string]$state2.baseline.machineName) 'download replaces baseline machineName'
    Assert-Equal $futureUtc ([string]$state2.baseline.createdUtc) 'download replaces baseline createdUtc'
    $fp2 = [string]$state2.baseline.contentFingerprint
    Assert-Match $fp2 '^[0-9a-f]{64}$' 'baseline after download fingerprint format'
    Assert-True ($fp2 -ne $fp1) 'baseline fingerprint changes with different content'

    $bytes3 = [System.Text.Encoding]::UTF8.GetBytes('bestin fresh upload after download baseline')
    [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox 'TBK900_10000.002'), $bytes3)
    $res3 = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res3.ExitCode 'baseline persistence second upload exit code'
    Assert-Equal '' $res3.StdErrTrim 'baseline persistence second upload stderr empty'
    $state3 = Read-JsonFile -Path $m.StateFile
    $uploadedId3 = [string]$state3.lastUploadedSetId
    $manifest3 = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $uploadedId3) 'manifest.json')
    Assert-True ($uploadedId3 -ne $uploadedId1) 'second upload gets new set ID'
    Assert-Equal $johnId ([string]$state3.lastDownloadedSetId) 'second upload preserves lastDownloadedSetId'
    Assert-Equal $uploadedId3 ([string]$state3.baseline.setId) 'second upload replaces baseline setId'
    Assert-Equal 'bestin' ([string]$state3.baseline.machineName) 'second upload replaces baseline machineName'
    Assert-Equal ([string]$manifest3.createdUtc) ([string]$state3.baseline.createdUtc) 'second upload baseline createdUtc matches manifest'
    $fp3 = [string]$state3.baseline.contentFingerprint
    Assert-Match $fp3 '^[0-9a-f]{64}$' 'second upload baseline fingerprint format'
    Assert-True ($fp3 -ne $fp2) 'second upload baseline fingerprint differs from downloaded content'
    $expectedUpload3 = 'Uploaded backup from Bestin: ' + $uploadedId3 + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expectedUpload3 $res3.StdOutTrim 'baseline persistence second upload message'
    Assert-NoStageLeftovers -Machine $m -Context 'baseline persistence'
}

function Test-IdenticalContentWorkflowAllowsSubsequentUpload {
    $ws = New-TestWorkspace
    $b = $ws.Bestin
    $j = $ws.John
    $bytesA = [System.Text.Encoding]::UTF8.GetBytes('shared content A across both machines')
    [System.IO.File]::WriteAllBytes((Join-Path $b.Outbox 'TBK900_10000.001'), $bytesA)
    $resB1 = Invoke-TallySync -Operation Upload -ConfigPath $b.ConfigPath
    Assert-Equal 0 $resB1.ExitCode 'identical workflow bestin first upload exit code'
    $stateB1 = Read-JsonFile -Path $b.StateFile
    $setB1 = [string]$stateB1.lastUploadedSetId
    $fpA = [string]$stateB1.baseline.contentFingerprint

    $resJD = Invoke-TallySync -Operation Download -ConfigPath $j.ConfigPath
    Assert-Equal 0 $resJD.ExitCode 'identical workflow john download exit code'
    $stateJD = Read-JsonFile -Path $j.StateFile
    Assert-Equal $setB1 ([string]$stateJD.baseline.setId) 'identical workflow john baseline set is bestin set'
    Assert-Equal $fpA ([string]$stateJD.baseline.contentFingerprint) 'identical workflow john baseline fingerprint matches A'

    [System.IO.File]::WriteAllBytes((Join-Path $j.Outbox 'TBK900_10000.001'), $bytesA)
    $resJ = Invoke-TallySync -Operation Upload -ConfigPath $j.ConfigPath
    Assert-Equal 0 $resJ.ExitCode 'identical workflow john identical upload exit code'
    Assert-Equal '' $resJ.StdErrTrim 'identical workflow john identical upload stderr empty'
    $setsAfterJ = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 2 $setsAfterJ.Count 'identical workflow archive gets a new set from john'
    $stateJ = Read-JsonFile -Path $j.StateFile
    $setJ = [string]$stateJ.lastUploadedSetId
    Assert-True ($setJ -ne $setB1) 'identical workflow john set ID differs from bestin set ID'
    $expectedJ = 'Uploaded backup from John: ' + $setJ + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expectedJ $resJ.StdOutTrim 'identical workflow john upload message'
    Assert-Equal $fpA ([string]$stateJ.baseline.contentFingerprint) 'identical workflow john uploaded fingerprint unchanged'
    Assert-Equal $setB1 ([string]$stateJ.lastDownloadedSetId) 'identical workflow john lastDownloaded preserved'
    $johnManifest = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $setJ) 'manifest.json')
    Assert-Equal $setB1 ([string]$johnManifest.basedOnSetId) 'identical workflow john manifest basedOnSetId is bestin set'
    Assert-Equal (Get-Sha256Bytes -Bytes $bytesA) (Get-FileSha256 -Path (Join-Path (Join-Path $ws.Archive $setJ) 'TBK900_10000.001')) 'identical workflow john published bytes match A'

    $bytesB = [System.Text.Encoding]::UTF8.GetBytes('new legitimate content B after duplicate uploads')
    [System.IO.File]::WriteAllBytes((Join-Path $b.Outbox 'TBK900_10000.001'), $bytesB)
    $resB2 = Invoke-TallySync -Operation Upload -ConfigPath $b.ConfigPath
    Assert-Equal 0 $resB2.ExitCode 'subsequent legitimate upload after identical content exit code'
    Assert-Equal '' $resB2.StdErrTrim 'subsequent legitimate upload stderr empty'
    $setsFinal = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 3 $setsFinal.Count 'subsequent legitimate upload publishes third set'
    $stateB2 = Read-JsonFile -Path $b.StateFile
    $setB2 = [string]$stateB2.lastUploadedSetId
    $expectedB2 = 'Uploaded backup from Bestin: ' + $setB2 + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expectedB2 $resB2.StdOutTrim 'subsequent legitimate upload message'
    Assert-True ($setB2 -ne $setB1 -and $setB2 -ne $setJ) 'subsequent legitimate upload gets unique set ID'
    $fpB2 = [string]$stateB2.baseline.contentFingerprint
    Assert-True ($fpB2 -ne $fpA) 'subsequent legitimate upload fingerprint changes for new content'
    Assert-NoStageLeftovers -Machine $b -Context 'identical workflow bestin'
    Assert-NoStageLeftovers -Machine $j -Context 'identical workflow john'
}

function Test-StaleRefusalRecoveryDownloadThenUpload {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $olderId = '2020-01-06_100000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $olderId -MachineName 'bestin' -CreatedUtc '2020-01-06T10:00:00Z' -Files @{ 'TBK900_10000.001' = 'bestin old restored data' })
    $down1 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $down1.ExitCode 'recovery setup download exit code'

    $newerId = '2020-01-06_110000_john'
    $newerBytes = [System.Text.Encoding]::UTF8.GetBytes('john newer work to download and restore')
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $newerId -MachineName 'john' -CreatedUtc '2020-01-06T11:00:00Z' -Files @{ 'TBK900_10000.001' = $newerBytes })
    $stalePath = Join-Path $m.Outbox 'TBK900_10000.001'
    $staleBytes = [System.Text.Encoding]::UTF8.GetBytes('bestin stale backup before recovery')
    [System.IO.File]::WriteAllBytes($stalePath, $staleBytes)
    $staleRes = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    $expectedRefusal = 'John has a newer backup. Click Download, restore it in Tally, then upload again.'
    Assert-CleanInvocation -Result $staleRes -ExpectedExitCode 1 -ExpectedMessage $expectedRefusal -Context 'recovery stale refusal'
    Assert-True ([System.IO.File]::Exists($stalePath)) 'recovery stale refusal leaves outbox backup'
    Assert-Equal (Get-Sha256Bytes -Bytes $staleBytes) (Get-FileSha256 -Path $stalePath) 'recovery stale refusal outbox bytes unchanged'

    $down2 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $manifestNewer = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $newerId) 'manifest.json')
    $expectedDownload = Get-ExpectedDownloadMessage -DisplayName 'John' -SetId $newerId -CreatedUtc ([string]$manifestNewer.createdUtc)
    Assert-CleanInvocation -Result $down2 -ExpectedExitCode 0 -ExpectedMessage $expectedDownload -Context 'recovery download newer set'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'TBK900_10000.001' = $newerBytes } -Context 'recovery restore newer set'
    $stateAfterDownload = Read-JsonFile -Path $m.StateFile
    Assert-Equal $newerId ([string]$stateAfterDownload.baseline.setId) 'recovery download updates baseline set'
    Assert-Equal 'john' ([string]$stateAfterDownload.baseline.machineName) 'recovery download baseline machine'
    Assert-True ([System.IO.File]::Exists($stalePath)) 'recovery download leaves outbox untouched'

    $freshBytes = [System.Text.Encoding]::UTF8.GetBytes('bestin new backup after download and restore')
    [System.IO.File]::WriteAllBytes($stalePath, $freshBytes)
    $upRes = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $upRes.ExitCode 'recovery upload after download exit code'
    Assert-Equal '' $upRes.StdErrTrim 'recovery upload after download stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 3 $sets.Count 'recovery upload publishes new set'
    $stateAfterUpload = Read-JsonFile -Path $m.StateFile
    $recoveredId = [string]$stateAfterUpload.lastUploadedSetId
    $expectedUpload = 'Uploaded backup from Bestin: ' + $recoveredId + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expectedUpload $upRes.StdOutTrim 'recovery upload message'
    $manifestRecovered = Read-JsonFile -Path (Join-Path (Join-Path $ws.Archive $recoveredId) 'manifest.json')
    Assert-Equal $newerId ([string]$manifestRecovered.basedOnSetId) 'recovery upload manifest basedOnSetId is downloaded john set'
    Assert-Equal $newerId ([string]$stateAfterUpload.lastDownloadedSetId) 'recovery upload preserves lastDownloadedSetId'
    Assert-Equal $recoveredId ([string]$stateAfterUpload.baseline.setId) 'recovery upload baseline set updated'
    Assert-Equal 'bestin' ([string]$stateAfterUpload.baseline.machineName) 'recovery upload baseline machine bestin'
    Assert-Equal (Get-Sha256Bytes -Bytes $freshBytes) (Get-FileSha256 -Path (Join-Path (Join-Path $ws.Archive $recoveredId) 'TBK900_10000.001')) 'recovery uploaded bytes published'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'TBK900_10000.001' = $newerBytes } -Context 'recovery restore untouched by upload'
    Assert-False ([System.IO.File]::Exists($stalePath)) 'recovery outbox cleaned after upload'
    Assert-NoStageLeftovers -Machine $m -Context 'recovery'
}

function Test-FingerprintEqualityAcrossSeededAndUploadedSets {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $contents = @{
        'TBK900_10000.001' = 'multi-file canonical content main'
        'TBK900.001' = 'multi-file canonical content pre6'
        'TBK900_10000.002' = 'multi-file canonical content repeat'
    }
    $seedA = '2020-01-07_100000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $seedA -MachineName 'john' -CreatedUtc '2020-01-07T10:00:00Z' -Files $contents -UppercaseHash)
    $downA = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $downA.ExitCode 'fingerprint seed A download exit code'
    $fpA = [string](Read-JsonFile -Path $m.StateFile).baseline.contentFingerprint
    Assert-Match $fpA '^[0-9a-f]{64}$' 'fingerprint seed A format'

    $seedB = '2020-01-07_110000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $seedB -MachineName 'bestin' -CreatedUtc '2020-01-07T11:00:00Z' -Files $contents)
    $downB = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $downB.ExitCode 'fingerprint seed B download exit code'
    $fpB = [string](Read-JsonFile -Path $m.StateFile).baseline.contentFingerprint
    Assert-Equal $fpA $fpB 'seeded sets with identical content and different id/machine/time/hash-case share fingerprint'

    $lowerContents = @{
        'tbk900_10000.001' = 'multi-file canonical content main'
        'tbk900.001' = 'multi-file canonical content pre6'
        'tbk900_10000.002' = 'multi-file canonical content repeat'
    }
    $seedC = '2020-01-07_120000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $seedC -MachineName 'john' -CreatedUtc '2020-01-07T12:00:00Z' -Files $lowerContents)
    $downC = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $downC.ExitCode 'fingerprint seed C download exit code'
    $fpC = [string](Read-JsonFile -Path $m.StateFile).baseline.contentFingerprint
    Assert-Equal $fpA $fpC 'seeded set with different filename case shares canonical fingerprint'

    foreach ($name in $contents.Keys) {
        Write-TextFile -Path (Join-Path $m.Outbox $name) -Text $contents[$name]
    }
    $upRes = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $upRes.ExitCode 'fingerprint uploaded set exit code'
    $stateUploaded = Read-JsonFile -Path $m.StateFile
    $fpUploaded = [string]$stateUploaded.baseline.contentFingerprint
    Assert-Equal $fpA $fpUploaded 'uploaded set fingerprint equals seeded sets fingerprint'
    $uploadedId = [string]$stateUploaded.lastUploadedSetId
    Assert-True ($uploadedId -ne $seedA -and $uploadedId -ne $seedB -and $uploadedId -ne $seedC) 'fingerprint test upload gets distinct set ID'
    Assert-Equal 'bestin' ([string]$stateUploaded.baseline.machineName) 'fingerprint test uploaded baseline machine'
    Assert-NoStageLeftovers -Machine $m -Context 'fingerprint equality'
}

function Test-RunLockContentionRefusalLeavesEverythingUntouched {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $seedId = '2026-12-23_100000_john'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $seedId -MachineName 'john' -CreatedUtc '2026-12-23T10:00:00Z' -Files @{ 'TBK900_10000.001' = 'seed archive content' })
    $outboxPath = Join-Path $m.Outbox 'TBK900_10000.001'
    $outboxBytes = [System.Text.Encoding]::UTF8.GetBytes('outbox backup must stay')
    [System.IO.File]::WriteAllBytes($outboxPath, $outboxBytes)
    $unrelatedPath = Join-Path $m.Outbox 'notes.txt'
    Write-TextFile -Path $unrelatedPath -Text 'unrelated stays'
    Write-TextFile -Path (Join-Path $m.Restore 'existing-restore.txt') -Text 'restore must stay'

    $expected = 'Tally Sync is already running on this PC. Wait for it to finish, then try again.'
    $holder = $null
    try {
        $holder = Start-LockHolder -Machine $m -Root $ws.Root -Mode 'kill' -Tag 'contention'
        Assert-True (Wait-ForFile -Path $holder.ReadyPath -TimeoutMs 10000) 'contention helper ready'
        Assert-True (Wait-ForLockHeld -LockPath $holder.LockPath -TimeoutMs 5000) 'contention helper holds lock'

        $outboxSnap = Get-ArchiveSnapshot -Archive $m.Outbox
        $restoreSnap = Get-ArchiveSnapshot -Archive $m.Restore
        $archiveSnap = Get-ArchiveSnapshot -Archive $ws.Archive
        $stateSnap = Get-StateDirSnapshot -Machine $m
        $workEntriesBefore = Get-DirectoryEntriesSnapshot -Path $m.WorkDir

        $resUp = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $resUp -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'locked Upload refusal'
        Assert-Equal $outboxSnap (Get-ArchiveSnapshot -Archive $m.Outbox) 'locked Upload leaves outbox untouched'
        Assert-Equal $restoreSnap (Get-ArchiveSnapshot -Archive $m.Restore) 'locked Upload leaves restore untouched'
        Assert-Equal $archiveSnap (Get-ArchiveSnapshot -Archive $ws.Archive) 'locked Upload leaves archive untouched'
        Assert-Equal $stateSnap (Get-StateDirSnapshot -Machine $m) 'locked Upload leaves state untouched'
        Assert-Equal $workEntriesBefore (Get-DirectoryEntriesSnapshot -Path $m.WorkDir) 'locked Upload creates no work entries'

        $resDown = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $resDown -ExpectedExitCode 1 -ExpectedMessage $expected -Context 'locked Download refusal'
        Assert-Equal $outboxSnap (Get-ArchiveSnapshot -Archive $m.Outbox) 'locked Download leaves outbox untouched'
        Assert-Equal $restoreSnap (Get-ArchiveSnapshot -Archive $m.Restore) 'locked Download leaves restore untouched'
        Assert-Equal $archiveSnap (Get-ArchiveSnapshot -Archive $ws.Archive) 'locked Download leaves archive untouched'
        Assert-Equal $stateSnap (Get-StateDirSnapshot -Machine $m) 'locked Download leaves state untouched'
        Assert-Equal $workEntriesBefore (Get-DirectoryEntriesSnapshot -Path $m.WorkDir) 'locked Download creates no work entries'

        $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
        Assert-Equal 2 $logLines.Count 'contention refusals logged twice'
        Assert-Match $logLines[0] '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \|' 'Upload contention log timestamp'
        Assert-Contains $logLines[0] 'machine=bestin' 'Upload contention log machine'
        Assert-Contains $logLines[0] 'operation=Upload' 'Upload contention log operation'
        Assert-Contains $logLines[0] 'outcome=refusal' 'Upload contention log outcome'
        Assert-Contains $logLines[0] 'setId= |' 'Upload contention log empty set ID'
        Assert-Contains $logLines[0] $expected 'Upload contention log message'
        Assert-Contains $logLines[0] 'run.lock' 'Upload contention log detail names lock file'
        Assert-Match $logLines[1] '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \|' 'Download contention log timestamp'
        Assert-Contains $logLines[1] 'machine=bestin' 'Download contention log machine'
        Assert-Contains $logLines[1] 'operation=Download' 'Download contention log operation'
        Assert-Contains $logLines[1] 'outcome=refusal' 'Download contention log outcome'
        Assert-Contains $logLines[1] $expected 'Download contention log message'
        Assert-Contains $logLines[1] 'run.lock' 'Download contention log detail names lock file'
    } finally {
        if ($null -ne $holder) { Stop-ChildProcess -Process $holder.Process }
    }

    Assert-True ([System.IO.File]::Exists($outboxPath)) 'contention still leaves outbox backup file'
    Assert-Equal (Get-Sha256Bytes -Bytes $outboxBytes) (Get-FileSha256 -Path $outboxPath) 'contention outbox backup bytes unchanged'
}

function Test-OverlappingUploadAndDownloadSecondRefusedFirstSucceeds {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $fileCount = 300
    $chunk = New-Object byte[] 4096
    for ($i = 0; $i -lt $chunk.Length; $i++) {
        $chunk[$i] = [byte](($i * 31 + $fileCount) % 251)
    }
    for ($i = 1; $i -le $fileCount; $i++) {
        $name = 'TBK900_10000.{0:D3}' -f $i
        [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox $name), $chunk)
    }
    Write-TextFile -Path (Join-Path $m.Outbox 'notes.txt') -Text 'unrelated outbox file stays'
    Write-TextFile -Path (Join-Path $m.Restore 'existing-restore.txt') -Text 'restore must remain untouched'
    $restoreBefore = Get-ArchiveSnapshot -Archive $m.Restore

    $expectedBusy = 'Tally Sync is already running on this PC. Wait for it to finish, then try again.'
    $lockPath = Join-Path $m.StateDir 'run.lock'
    $firstHandle = $null
    $secondHandle = $null
    $firstResult = $null
    $secondResult = $null
    try {
        $firstHandle = Start-TallySyncProcess -Operation Upload -ConfigPath $m.ConfigPath
        Assert-True (Wait-ForLockHeld -LockPath $lockPath -TimeoutMs 30000) 'first overlapping Upload acquired lock'
        Assert-False $firstHandle.Process.HasExited 'first overlapping Upload still running when second starts'

        $secondHandle = Start-TallySyncProcess -Operation Download -ConfigPath $m.ConfigPath
        $secondResult = Complete-TallySyncProcess -Handle $secondHandle -TimeoutMs 60000
        $secondHandle = $null
        Assert-False $secondResult.TimedOut 'second overlapping Download exited'
        Assert-CleanInvocation -Result $secondResult -ExpectedExitCode 1 -ExpectedMessage $expectedBusy -Context 'overlapping Download refusal'

        $firstResult = Complete-TallySyncProcess -Handle $firstHandle -TimeoutMs 180000
        $firstHandle = $null
        Assert-False $firstResult.TimedOut 'first overlapping Upload exited'
    } finally {
        if ($null -ne $secondHandle) { Stop-ChildProcess -Process $secondHandle.Process }
        if ($null -ne $firstHandle) { Stop-ChildProcess -Process $firstHandle.Process }
    }

    Assert-True ($null -ne $firstResult) 'first overlapping Upload produced a result'
    Assert-True ($null -ne $secondResult) 'second overlapping Download produced a result'
    if ($null -ne $firstResult) {
        Assert-Equal 0 $firstResult.ExitCode 'first overlapping Upload exit code'
        Assert-Equal '' $firstResult.StdErrTrim 'first overlapping Upload stderr empty'
    }
    $state = Read-JsonFile -Path $m.StateFile
    $setId = [string]$state.lastUploadedSetId
    $expectedSuccess = 'Uploaded backup from Bestin: ' + $setId + '. Dropbox is syncing to the other PC.'
    if ($null -ne $firstResult) {
        Assert-Equal $expectedSuccess $firstResult.StdOutTrim 'first overlapping Upload success message'
    }
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets.Count 'overlapping first Upload publishes one set'
    if ($sets.Count -eq 1) {
        Assert-Equal $setId ([System.IO.Path]::GetFileName($sets[0])) 'overlapping published set matches state'
    }
    $remainingBackups = @([System.IO.Directory]::GetFiles($m.Outbox) | Where-Object { [System.IO.Path]::GetFileName($_) -match '^(?i:TBK900.*\.0.*)$' })
    Assert-Equal 0 $remainingBackups.Count 'overlapping first Upload cleans all backup files from outbox'
    Assert-True ([System.IO.File]::Exists((Join-Path $m.Outbox 'notes.txt'))) 'overlapping first Upload keeps unrelated outbox file'
    Assert-Equal $restoreBefore (Get-ArchiveSnapshot -Archive $m.Restore) 'overlapping refusal leaves restore untouched'
    Assert-NoStageLeftovers -Machine $m -Context 'overlapping Upload and Download'

    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLines.Count 'overlapping run logs contention and success'
    $refusalLine = $null
    $successLine = $null
    foreach ($line in $logLines) {
        Assert-Match $line '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \|' 'overlapping log timestamp'
        if ($line -match 'operation=Download') { $refusalLine = $line }
        if ($line -match 'operation=Upload') { $successLine = $line }
    }
    Assert-True ($null -ne $refusalLine) 'overlapping refusal log exists'
    Assert-True ($null -ne $successLine) 'overlapping first success log exists'
    if ($null -ne $refusalLine) {
        Assert-Contains $refusalLine 'machine=bestin' 'overlapping refusal log machine'
        Assert-Contains $refusalLine 'outcome=refusal' 'overlapping refusal log outcome'
        Assert-Contains $refusalLine $expectedBusy 'overlapping refusal log message'
        Assert-Contains $refusalLine 'run.lock' 'overlapping refusal log detail'
    }
    if ($null -ne $successLine) {
        Assert-Contains $successLine 'machine=bestin' 'overlapping success log machine'
        Assert-Contains $successLine 'outcome=success' 'overlapping success log outcome'
        Assert-Contains $successLine ('setId=' + $setId) 'overlapping success log set ID'
        Assert-Contains $successLine $expectedSuccess 'overlapping success log message'
    }
}

function Test-RunLockReleasedAfterHolderExitsNormally {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $backupPath = Join-Path $m.Outbox 'TBK900_10000.001'
    $bytes = [System.Text.Encoding]::UTF8.GetBytes('fresh upload after normal holder exit')
    [System.IO.File]::WriteAllBytes($backupPath, $bytes)
    $expectedBusy = 'Tally Sync is already running on this PC. Wait for it to finish, then try again.'
    $lockPath = Join-Path $m.StateDir 'run.lock'
    $holder = $null
    $holderExited = $false
    try {
        $holder = Start-LockHolder -Machine $m -Root $ws.Root -Mode 'release' -Tag 'normal'
        Assert-True (Wait-ForFile -Path $holder.ReadyPath -TimeoutMs 10000) 'normal-exit holder ready'
        Assert-True (Wait-ForLockHeld -LockPath $holder.LockPath -TimeoutMs 5000) 'normal-exit holder holds lock'

        $res1 = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $res1 -ExpectedExitCode 1 -ExpectedMessage $expectedBusy -Context 'Upload refused before normal holder exit'
        Assert-True ([System.IO.File]::Exists($backupPath)) 'refused Upload keeps backup before normal holder exit'
        Assert-Equal 0 (Get-ArchiveSetDirs -Archive $ws.Archive).Count 'refused Upload publishes no set before normal holder exit'
        Assert-False ([System.IO.File]::Exists($m.StateFile)) 'refused Upload creates no state before normal holder exit'

        Write-TextFile -Path $holder.ReleasePath -Text 'release'
        $holderExited = $holder.Process.WaitForExit(10000)
        Assert-True $holderExited 'normal-exit holder exits after release signal'
        if ($holderExited) {
            $holder.Process.Dispose()
            $holder.Process = $null
        }
    } finally {
        if ($null -ne $holder -and $null -ne $holder.Process) { Stop-ChildProcess -Process $holder.Process }
    }

    Assert-True (Wait-ForLockFree -LockPath $lockPath -TimeoutMs 5000) 'lock file free after normal holder exit'
    $res2 = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $res2.ExitCode 'fresh Upload after normal holder exit exit code'
    Assert-Equal '' $res2.StdErrTrim 'fresh Upload after normal holder exit stderr empty'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets.Count 'fresh Upload after normal holder exit publishes one set'
    $state = Read-JsonFile -Path $m.StateFile
    $setId = [string]$state.lastUploadedSetId
    $expectedSuccess = 'Uploaded backup from Bestin: ' + $setId + '. Dropbox is syncing to the other PC.'
    Assert-Equal $expectedSuccess $res2.StdOutTrim 'fresh Upload after normal holder exit message'
    Assert-False ([System.IO.File]::Exists($backupPath)) 'fresh Upload after normal holder exit cleans outbox'
    Assert-NoStageLeftovers -Machine $m -Context 'normal holder exit recovery'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLines.Count 'normal holder exit logs refusal and fresh success'
    Assert-Contains $logLines[0] 'outcome=refusal' 'normal holder exit refusal logged'
    Assert-Contains $logLines[0] $expectedBusy 'normal holder exit refusal log message'
    Assert-Contains $logLines[1] 'outcome=success' 'normal holder exit fresh success logged'
}

function Test-RunLockReleasedAfterHolderForceTerminated {
    $ws = New-TestWorkspace
    $m = $ws.John
    $setId = '2026-12-23_120000_bestin'
    [void](New-ArchiveSetFixture -Archive $ws.Archive -SetId $setId -MachineName 'bestin' -CreatedUtc '2026-12-23T12:00:00Z' -Files @{ 'TBK900_10000.001' = 'download after killed holder' })
    Write-TextFile -Path (Join-Path $m.Restore 'existing-restore.txt') -Text 'restore untouched while holder alive'
    $archiveBefore = Get-ArchiveSnapshot -Archive $ws.Archive
    $restoreBefore = Get-ArchiveSnapshot -Archive $m.Restore
    $expectedBusy = 'Tally Sync is already running on this PC. Wait for it to finish, then try again.'
    $lockPath = Join-Path $m.StateDir 'run.lock'
    $holder = $null
    $holderStopped = $false
    try {
        $holder = Start-LockHolder -Machine $m -Root $ws.Root -Mode 'kill' -Tag 'killed'
        Assert-True (Wait-ForFile -Path $holder.ReadyPath -TimeoutMs 10000) 'killed holder ready'
        Assert-True (Wait-ForLockHeld -LockPath $holder.LockPath -TimeoutMs 5000) 'killed holder holds lock'

        $res1 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
        Assert-CleanInvocation -Result $res1 -ExpectedExitCode 1 -ExpectedMessage $expectedBusy -Context 'Download refused before holder killed'
        Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'refused Download leaves archive before holder killed'
        Assert-Equal $restoreBefore (Get-ArchiveSnapshot -Archive $m.Restore) 'refused Download leaves restore before holder killed'
        Assert-False ([System.IO.File]::Exists($m.StateFile)) 'refused Download creates no state before holder killed'
        $logLinesBefore = @([System.IO.File]::ReadAllLines($m.LogFile))
        Assert-Equal 1 $logLinesBefore.Count 'refusal before holder killed logged once'
        Assert-Contains $logLinesBefore[0] 'outcome=refusal' 'refusal before holder killed log outcome'
        Assert-Contains $logLinesBefore[0] $expectedBusy 'refusal before holder killed log message'

        if (-not $holder.Process.HasExited) { $holder.Process.Kill() }
        $exited = $holder.Process.WaitForExit(10000)
        Assert-True $exited 'force-terminated holder exits'
        if ($exited) {
            $holder.Process.Dispose()
            $holder.Process = $null
            $holderStopped = $true
        }
    } finally {
        if ($null -ne $holder -and $null -ne $holder.Process) { Stop-ChildProcess -Process $holder.Process }
    }

    Assert-True (Wait-ForLockFree -LockPath $lockPath -TimeoutMs 5000) 'lock free after holder force-terminated'
    Assert-True ([System.IO.File]::Exists($lockPath)) 'lock file remains after holder force-terminated'
    $res2 = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    $expectedSuccess = Get-ExpectedDownloadMessage -DisplayName 'Bestin' -SetId $setId -CreatedUtc '2026-12-23T12:00:00Z'
    Assert-CleanInvocation -Result $res2 -ExpectedExitCode 0 -ExpectedMessage $expectedSuccess -Context 'fresh Download after holder killed'
    Assert-RestoreFiles -RestoreDir $m.Restore -Expected @{ 'TBK900_10000.001' = 'download after killed holder' } -Context 'restore after holder killed'
    Assert-Equal $archiveBefore (Get-ArchiveSnapshot -Archive $ws.Archive) 'fresh Download keeps archive unchanged'
    $state = Read-JsonFile -Path $m.StateFile
    Assert-Equal $setId ([string]$state.lastDownloadedSetId) 'fresh Download state lastDownloadedSetId'
    Assert-Equal $setId ([string]$state.baseline.setId) 'fresh Download state baseline setId'
    Assert-Equal ([long]0) ([long](New-Object System.IO.FileInfo($lockPath)).Length) 'lock file stays empty after reuse'
    Assert-NoStageLeftovers -Machine $m -Context 'killed holder recovery'
    $logLines = @([System.IO.File]::ReadAllLines($m.LogFile))
    Assert-Equal 2 $logLines.Count 'killed holder logs refusal and fresh success'
    Assert-Contains $logLines[0] 'outcome=refusal' 'killed holder refusal logged'
    Assert-Contains $logLines[0] $expectedBusy 'killed holder refusal log message'
    Assert-Contains $logLines[1] 'outcome=success' 'killed holder fresh success logged'
    Assert-Contains $logLines[1] ('setId=' + $setId) 'killed holder fresh success log set ID'
}

function Test-RunLocksIndependentPerPcOnSharedArchive {
    $ws = New-TestWorkspace
    $b = $ws.Bestin
    $j = $ws.John
    $johnBytes = [System.Text.Encoding]::UTF8.GetBytes('john upload while bestin lock held')
    [System.IO.File]::WriteAllBytes((Join-Path $j.Outbox 'TBK900_10000.001'), $johnBytes)
    $holder = $null
    try {
        $holder = Start-LockHolder -Machine $b -Root $ws.Root -Mode 'kill' -Tag 'independent'
        Assert-True (Wait-ForFile -Path $holder.ReadyPath -TimeoutMs 10000) 'independent holder ready'
        Assert-True (Wait-ForLockHeld -LockPath $holder.LockPath -TimeoutMs 5000) 'bestin lock held for independent test'
        $bestinStateBefore = Get-StateDirSnapshot -Machine $b

        $res = Invoke-TallySync -Operation Upload -ConfigPath $j.ConfigPath
        $stateJ = Read-JsonFile -Path $j.StateFile
        $setId = [string]$stateJ.lastUploadedSetId
        $expected = 'Uploaded backup from John: ' + $setId + '. Dropbox is syncing to the other PC.'
        Assert-CleanInvocation -Result $res -ExpectedExitCode 0 -ExpectedMessage $expected -Context 'john upload while bestin lock held'
        $sets = Get-ArchiveSetDirs -Archive $ws.Archive
        Assert-Equal 1 $sets.Count 'independent john upload publishes one set to shared archive'
        if ($sets.Count -eq 1) {
            Assert-Equal $setId ([System.IO.Path]::GetFileName($sets[0])) 'independent john set matches state'
            $manifest = Read-JsonFile -Path (Join-Path $sets[0] 'manifest.json')
            Assert-Equal 'john' ([string]$manifest.machineName) 'independent archiving machine is john'
        }
        Assert-True ([System.IO.File]::Exists((Join-Path $j.StateDir 'run.lock'))) 'john has its own local lock file'
        Assert-True ([System.IO.File]::Exists($j.StateFile)) 'john state written while bestin locked'
        Assert-True ([System.IO.File]::Exists($holder.LockPath)) 'bestin lock file still present'
        Assert-True (Test-LockFileHeld -LockPath $holder.LockPath) 'bestin lock remains held after john success'
        Assert-False ([System.IO.File]::Exists($b.StateFile)) 'held bestin state not written by john'
        Assert-Equal $bestinStateBefore (Get-StateDirSnapshot -Machine $b) 'held bestin state dir unchanged by john success'
        Assert-False ([System.IO.File]::Exists($b.LogFile)) 'held bestin log untouched by john success'
        Assert-False ([System.IO.File]::Exists((Join-Path $b.Outbox 'TBK900_10000.001'))) 'bestin outbox untouched by john success'
        Assert-NoStageLeftovers -Machine $j -Context 'independent john upload'
    } finally {
        if ($null -ne $holder) { Stop-ChildProcess -Process $holder.Process }
    }
}

function Test-NoRunLockArtifactInSharedArchive {
    $ws = New-TestWorkspace
    $m = $ws.Bestin
    $bytes = [System.Text.Encoding]::UTF8.GetBytes('lock artifact check backup bytes')
    [System.IO.File]::WriteAllBytes((Join-Path $m.Outbox 'TBK900_10000.001'), $bytes)

    $resUp = Invoke-TallySync -Operation Upload -ConfigPath $m.ConfigPath
    Assert-Equal 0 $resUp.ExitCode 'lock artifact check upload exit code'
    $resDown = Invoke-TallySync -Operation Download -ConfigPath $m.ConfigPath
    Assert-Equal 0 $resDown.ExitCode 'lock artifact check download exit code'

    $lockPath = Join-Path $m.StateDir 'run.lock'
    Assert-True ([System.IO.File]::Exists($lockPath)) 'local run.lock exists in state dir'
    Assert-Equal ([long]0) ([long](New-Object System.IO.FileInfo($lockPath)).Length) 'local run.lock is empty'
    $localLockFiles = @([System.IO.Directory]::GetFiles($m.StateDir, 'run.lock', [System.IO.SearchOption]::TopDirectoryOnly))
    Assert-Equal 1 $localLockFiles.Count 'exactly one local run.lock in state dir'

    $archiveLockFiles = @([System.IO.Directory]::GetFiles($ws.Archive, 'run.lock', [System.IO.SearchOption]::AllDirectories))
    Assert-Equal 0 $archiveLockFiles.Count 'no run.lock anywhere in shared archive'
    $dropboxRoot = [System.IO.Path]::GetDirectoryName($ws.Archive.TrimEnd([char[]]@('\', '/')))
    $dropboxLockLike = @([System.IO.Directory]::GetFiles($dropboxRoot, '*run.lock*', [System.IO.SearchOption]::AllDirectories))
    Assert-Equal 0 $dropboxLockLike.Count 'no run lock artifact anywhere in shared Dropbox folder'
    $archiveRootFiles = @([System.IO.Directory]::GetFiles($ws.Archive))
    Assert-Equal 0 $archiveRootFiles.Count 'shared archive root has no lock or stray files'
    $sets = Get-ArchiveSetDirs -Archive $ws.Archive
    Assert-Equal 1 $sets.Count 'lock artifact check leaves one archive set'
    if ($sets.Count -eq 1) {
        $setEntries = @([System.IO.Directory]::GetFileSystemEntries($sets[0]))
        Assert-Equal 2 $setEntries.Count 'archive set contains only backup file and manifest'
    }
}

Write-Host 'Running Tally Sync entrypoint tests...'
Write-Host ''

Run-Test -Name 'Single-file pre-6.0 Upload' -Body { Test-SingleFilePre60Upload }
Run-Test -Name 'Multi-file 6.0+ Upload includes .002 and ignores unrelated files' -Body { Test-MultiFile60PlusUpload }
Run-Test -Name 'Sequential uploads keep history, set basedOnSetId, append log' -Body { Test-SequentialUploadsHistoryAndBaseline }
Run-Test -Name 'Two machines share archive and derive identical content fingerprint' -Body { Test-TwoMachinesSharedArchiveIdenticalContent }
Run-Test -Name 'No matching backup refusal' -Body { Test-NoBackupFilesRefusal }
Run-Test -Name 'Missing outbox folder refusal' -Body { Test-MissingOutboxFolder }
Run-Test -Name 'Missing Dropbox archive folder refusal' -Body { Test-MissingArchiveFolder }
Run-Test -Name 'Missing, malformed, incomplete, or relative config' -Body { Test-InvalidOrMissingConfig }
Run-Test -Name 'Locked outbox backup file refusal' -Body { Test-LockedOutboxFile }
Run-Test -Name 'Empty outbox refusal' -Body { Test-EmptyOutboxRefusal }
Run-Test -Name 'Source backup changed during copy refuses and leaves outbox untouched' -Body { Test-SourceChangeDuringCopyRefusal }
Run-Test -Name 'Same-second set ID collision publishes under _2 with matching manifest' -Body { Test-SameSecondSetIdCollisionSuffix }
Run-Test -Name 'Destination verification failure rolls back only new set and logs technical failure' -Body { Test-DestinationVerificationFailureRollback }
Run-Test -Name 'Outbox cleanup failure warns, keeps published set/state, and targets only uploaded files' -Body { Test-OutboxCleanupFailureWarning }
Run-Test -Name 'Default config path when config is absent' -Body { Test-DefaultConfigPathMissing }
Run-Test -Name 'Bestin and John config templates' -Body { Test-ConfigTemplatesHaveAllFields }
Run-Test -Name 'Upload to Download round trip in both directions' -Body { Test-UploadDownloadRoundTripBothDirections }
Run-Test -Name 'Download selects newest createdUtc, ignoring folder-name order and unpublished folders' -Body { Test-DownloadSelectsNewestCreatedUtcNotFolderName }
Run-Test -Name 'Download tie-breaks equal createdUtc by setId ordinal' -Body { Test-DownloadTieBreaksBySetIdOrdinal }
Run-Test -Name 'Download preserves multi-file exact Tally filenames and leaves archive untouched' -Body { Test-DownloadMultiFileExactNamesAndArchiveUnchanged }
Run-Test -Name 'Download validation failures refuse without fallback and leave restore intact' -Body { Test-DownloadValidationFailuresNoFallback }
Run-Test -Name 'Download with no Dropbox backups refusal' -Body { Test-DownloadNoBackupsRefusal }
Run-Test -Name 'Download restore file locked refusal' -Body { Test-DownloadRestoreLockedRefusal }
Run-Test -Name 'Download missing Dropbox archive refusal' -Body { Test-DownloadMissingArchiveRefusal }
Run-Test -Name 'Download malformed manifest aborts without fallback' -Body { Test-DownloadMalformedManifestNoFallback }
Run-Test -Name 'Download invalid or unsupported manifest schema aborts without fallback' -Body { Test-DownloadInvalidManifestSchemasNoFallback }
Run-Test -Name 'Download rejects wrong-case manifest fields and empty basedOnSetId without fallback' -Body { Test-DownloadManifestCaseSensitiveFieldsAndBasedOnValidation }
Run-Test -Name 'Download accepts null and non-empty basedOnSetId in valid manifests' -Body { Test-DownloadAcceptsNullAndNonEmptyBasedOnSetId }
Run-Test -Name 'Download rejects wrong-case state schemaVersion without touching restore, archive, or state' -Body { Test-StateCaseSensitiveSchemaVersion }
Run-Test -Name 'Download staged re-verification mismatch refuses without touching restore' -Body { Test-DownloadStagedReVerificationMismatchRefusal }
Run-Test -Name 'Download restore file locked in nested folder refusal' -Body { Test-DownloadRestoreLockedNestedFileRefusal }
Run-Test -Name 'Download creates absent or empty restore folder and swaps cleanly' -Body { Test-DownloadCreatesRestoreOnDemandAbsentAndEmpty }
Run-Test -Name 'Download post-swap state write failure rolls back previous restore' -Body { Test-DownloadSwapRollbackOnStateWriteFailure }
Run-Test -Name 'Download induced swap failure rolls back previous restore and cleans staging' -Body { Test-DownloadSwapFailureRollsBackPreviousRestore }
Run-Test -Name 'Stale upload guard refuses other-PC newer different content and leaves everything intact' -Body { Test-UploadGuardRefusesStaleUploadFromOtherPc }
Run-Test -Name 'Stale upload guard refuses other-PC set when baseline is absent' -Body { Test-UploadGuardRefusesWithoutBaseline }
Run-Test -Name 'Stale upload guard allows upload when archive has no sets' -Body { Test-UploadGuardAllowsWhenNoArchiveSets }
Run-Test -Name 'Stale upload guard ignores malformed or unreadable manifest folders' -Body { Test-UploadGuardIgnoresMalformedManifestFolders }
Run-Test -Name 'Stale upload guard allows own newest archive set' -Body { Test-UploadGuardAllowsOwnNewestSet }
Run-Test -Name 'Stale upload guard allows newest set not newer than baseline' -Body { Test-UploadGuardAllowsNewestNotNewerThanBaseline }
Run-Test -Name 'Stale upload guard allows other-PC newest with equal fingerprint case-insensitively' -Body { Test-UploadGuardAllowsEqualFingerprintFromOtherPc }
Run-Test -Name 'Baseline updates from Upload and Download persist across separate processes' -Body { Test-BaselineUpdatesPersistAcrossProcesses }
Run-Test -Name 'Identical-content upload from both PCs allows subsequent legitimate upload' -Body { Test-IdenticalContentWorkflowAllowsSubsequentUpload }
Run-Test -Name 'Stale refusal recovers via Download then new upload succeeds end to end' -Body { Test-StaleRefusalRecoveryDownloadThenUpload }
Run-Test -Name 'Content fingerprint matches across seeded and uploaded identical-content sets' -Body { Test-FingerprintEqualityAcrossSeededAndUploadedSets }
Run-Test -Name 'Run lock contention refusal leaves outbox, restore, archive, state, work untouched and logs refusal' -Body { Test-RunLockContentionRefusalLeavesEverythingUntouched }
Run-Test -Name 'Overlapping Upload and Download children: second refused, first completes successfully' -Body { Test-OverlappingUploadAndDownloadSecondRefusedFirstSucceeds }
Run-Test -Name 'Run lock released after holder exits normally and fresh Upload succeeds' -Body { Test-RunLockReleasedAfterHolderExitsNormally }
Run-Test -Name 'Run lock released after holder is force-terminated and fresh Download succeeds' -Body { Test-RunLockReleasedAfterHolderForceTerminated }
Run-Test -Name 'Run locks are independent per PC while sharing one Dropbox archive' -Body { Test-RunLocksIndependentPerPcOnSharedArchive }
Run-Test -Name 'Run lock artifact stays in local state area, not shared Dropbox archive' -Body { Test-NoRunLockArtifactInSharedArchive }

Write-Host ''
Write-Host '=== Test Summary ==='
$passed = 0
$failed = 0
foreach ($r in $script:Results) {
    if ($r.Passed) {
        $passed = $passed + 1
        Write-Host ('PASS  ' + $r.Name)
    } else {
        $failed = $failed + 1
        Write-Host ('FAIL  ' + $r.Name + ' (' + $r.Failures + ' failed assertion(s))')
    }
}
Write-Host ('Tests: ' + $script:Results.Count + ' total, ' + $passed + ' passed, ' + $failed + ' failed')
if ($script:TotalFailures -gt 0) {
    Write-Host ('Assertion failures: ' + $script:TotalFailures)
    exit 1
}
exit 0
