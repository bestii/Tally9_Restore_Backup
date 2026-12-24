param(
    [string]$Operation,
    [string]$ConfigPath = 'C:\TallySync\tally-sync.config.json'
)

$ErrorActionPreference = 'Stop'

$script:DefaultConfigPath = 'C:\TallySync\tally-sync.config.json'

$script:MsgNoBackup = 'No Tally backup found. Run Tally Backup first, then click Upload again.'
$script:MsgLocked = 'The backup file is still being written or open. Close Tally and try Upload again.'
$script:MsgDropboxMissing = 'Dropbox folder not found. Make sure Dropbox is running and the TallySync folder is available offline.'
$script:MsgNoDropboxBackups = 'No backup found in Dropbox yet. Upload a backup from one of the PCs first.'
$script:MsgCloseTally = 'Close Tally, then click Download again.'
$script:MsgAlreadyRunning = 'Tally Sync is already running on this PC. Wait for it to finish, then try again.'
$script:MsgMissingOutbox = 'Backup folder not found at {0}. Check Tally''s backup destination and try again.'
$script:MsgNotSetup = 'Tally Sync is not set up correctly. Check C:\TallySync\tally-sync.config.json.'
$script:MsgGeneric = 'Backup transfer failed. Your existing files were kept. See C:\TallySync\logs\sync.log.'
$script:MsgCleanupWarning = 'Backup uploaded, but old files could not be removed from the outbox. Check C:\TallySync\outbox before the next Tally Backup. See C:\TallySync\logs\sync.log.'
$script:MsgUploadSuccess = 'Uploaded backup from {0}: {1}. Dropbox is syncing to the other PC.'
$script:MsgStaleUpload = '{0} has a newer backup. Click Download, restore it in Tally, then upload again.'
$script:MsgIncompleteWithSource = 'The newest backup from {0} is still syncing. Wait for Dropbox to finish, then click Download again.'
$script:MsgIncompleteNoSource = 'The newest backup is still syncing. Wait for Dropbox to finish, then click Download again.'
$script:MsgDownloadSuccess = 'Downloaded backup from {0}: {1}, created {2}. Open Tally Restore.'

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:CurrentSetId = $null

function New-TallyResult {
    param(
        [string]$Outcome,
        [int]$ExitCode,
        [string]$Message,
        [string]$SetId,
        [string]$Detail
    )
    $sid = $null
    if (-not [string]::IsNullOrEmpty($SetId)) { $sid = $SetId }
    $det = ''
    if ($null -ne $Detail) { $det = $Detail }
    return [pscustomobject]@{
        Outcome = $Outcome
        ExitCode = $ExitCode
        Message = $Message
        SetId = $sid
        Detail = $det
    }
}

function Get-ExactJsonProperty {
    param(
        $Object,
        [string]$Name
    )
    if ($null -eq $Object) { return $null }
    foreach ($prop in @($Object.PSObject.Properties)) {
        if ($prop.Name -ceq $Name) { return $prop }
    }
    return $null
}

function Read-TallyConfig {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Config path is empty.' }
    if (-not [System.IO.File]::Exists($Path)) { throw 'Config file does not exist.' }
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'Config file is empty.' }
    try {
        $obj = $raw | ConvertFrom-Json
    } catch {
        throw ('Config file is not valid JSON: ' + $_.Exception.Message)
    }
    if ($null -eq $obj -or $obj -isnot [System.Management.Automation.PSCustomObject]) {
        throw 'Config must be a JSON object.'
    }

    $required = @('machineName', 'displayName', 'dropboxArchiveDir', 'backupOutboxDir', 'restoreDir', 'stateDir', 'logDir', 'workDir')
    $cfg = @{}
    foreach ($name in $required) {
        $prop = Get-ExactJsonProperty -Object $obj -Name $name
        if ($null -eq $prop) { throw ('Missing config field: ' + $name) }
        $value = $prop.Value
        if ($value -isnot [string]) { throw ('Config field is not a string: ' + $name) }
        if ([string]::IsNullOrWhiteSpace($value)) { throw ('Config field is empty: ' + $name) }
        $cfg[$name] = $value.Trim()
    }

    if ($cfg['machineName'] -notmatch '^[a-z0-9][a-z0-9_-]*$') {
        throw 'machineName must be a lowercase identifier.'
    }

    $pathFields = @('dropboxArchiveDir', 'backupOutboxDir', 'restoreDir', 'stateDir', 'logDir', 'workDir')
    foreach ($field in $pathFields) {
        $p = $cfg[$field]
        $driveAbsolute = ($p -match '^[A-Za-z]:[\\/]')
        $uncAbsolute = ($p -match '^\\\\[^\\/]+[\\/][^\\/]+')
        if (-not $driveAbsolute -and -not $uncAbsolute) {
            throw ('Config path is not absolute: ' + $field)
        }
        if ($p -match '[*?"<>|]') {
            throw ('Config path contains invalid characters: ' + $field)
        }
        try {
            $cfg[$field] = [System.IO.Path]::GetFullPath($p)
        } catch {
            throw ('Config path is invalid: ' + $field)
        }
    }

    return $cfg
}

function Add-TallyLog {
    param(
        [string]$LogDir,
        [string]$MachineName,
        [string]$Operation,
        [string]$Outcome,
        [string]$SetId,
        [string]$Message,
        [string]$Detail
    )
    try {
        if ([string]::IsNullOrWhiteSpace($LogDir)) { return }
        if (-not [System.IO.Directory]::Exists($LogDir)) {
            [void][System.IO.Directory]::CreateDirectory($LogDir)
        }
        $logPath = [System.IO.Path]::Combine($LogDir, 'sync.log')
        $ts = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
        $sid = ''
        if (-not [string]::IsNullOrEmpty($SetId)) { $sid = $SetId }
        $cleanMsg = ''
        if ($null -ne $Message) { $cleanMsg = ($Message -replace "`r|`n", ' ') }
        $cleanDetail = ''
        if ($null -ne $Detail) { $cleanDetail = ($Detail -replace "`r|`n", ' ') }
        $line = '{0} | machine={1} | operation={2} | outcome={3} | setId={4} | message={5} | detail={6}' -f $ts, $MachineName, $Operation, $Outcome, $sid, $cleanMsg, $cleanDetail
        $bytes = $script:Utf8NoBom.GetBytes($line + "`r`n")
        $attempts = 20
        for ($i = 1; $i -le $attempts; $i++) {
            $fs = $null
            try {
                $fs = [System.IO.File]::Open($logPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
                $fs.Write($bytes, 0, $bytes.Length)
                $fs.Flush()
                break
            } catch {
                if ($i -ge $attempts) { throw }
                Start-Sleep -Milliseconds 25
            } finally {
                if ($null -ne $fs) { $fs.Dispose() }
            }
        }
    } catch {
        # Logging must never mask the user-facing result.
    }
}

function Enter-TallyRunLock {
    param([string]$StateDir)
    if (-not [System.IO.Directory]::Exists($StateDir)) {
        [void][System.IO.Directory]::CreateDirectory($StateDir)
    }
    $lockPath = [System.IO.Path]::Combine($StateDir, 'run.lock')
    $stream = $null
    try {
        # Exclusive OS-owned handle: Windows releases it automatically when this
        # process exits, crashes, or is force-terminated. The empty lock file is
        # intentionally left in place and reused via OpenOrCreate.
        $stream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        return [pscustomobject]@{
            Acquired = $true
            Stream = $stream
            Path = $lockPath
            Detail = ''
        }
    } catch [System.IO.IOException] {
        if ($null -ne $stream) { try { $stream.Dispose() } catch { } }
        return [pscustomobject]@{
            Acquired = $false
            Stream = $null
            Path = $lockPath
            Detail = ('Could not acquire run lock {0}: {1}' -f $lockPath, $_.Exception.Message)
        }
    } catch [System.UnauthorizedAccessException] {
        if ($null -ne $stream) { try { $stream.Dispose() } catch { } }
        return [pscustomobject]@{
            Acquired = $false
            Stream = $null
            Path = $lockPath
            Detail = ('Could not acquire run lock {0}: {1}' -f $lockPath, $_.Exception.Message)
        }
    } catch {
        if ($null -ne $stream) { try { $stream.Dispose() } catch { } }
        throw
    }
}

function Get-Sha256File {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        $bytes = $sha.ComputeHash($stream)
    } finally {
        if ($null -ne $stream) { $stream.Dispose() }
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
}

function Get-Sha256Text {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
    } finally {
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
}

function Get-ContentFingerprint {
    param($Files)
    $byName = @{}
    foreach ($f in @($Files)) {
        $key = ([string]$f['name']).ToLowerInvariant()
        if ([string]::IsNullOrEmpty($key)) { continue }
        $byName[$key] = [ordered]@{
            name = $key
            size = [long]$f['size']
            sha256 = ([string]$f['sha256']).ToLowerInvariant()
        }
    }
    $keys = [string[]]@($byName.Keys)
    if ($keys.Count -eq 0) {
        return (Get-Sha256Text -Text '')
    }
    [Array]::Sort($keys, [System.StringComparer]::Ordinal)
    $sb = New-Object System.Text.StringBuilder
    foreach ($key in $keys) {
        $entry = $byName[$key]
        $sizeText = ([long]$entry['size']).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        [void]$sb.Append([string]$entry['name'])
        [void]$sb.Append("`t")
        [void]$sb.Append($sizeText)
        [void]$sb.Append("`t")
        [void]$sb.Append([string]$entry['sha256'])
        [void]$sb.Append("`n")
    }
    return (Get-Sha256Text -Text $sb.ToString())
}

function Test-PlainFileName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($Name -ne $Name.Trim()) { return $false }
    if ($Name -eq '.' -or $Name -eq '..') { return $false }
    if ($Name.EndsWith('.') -or $Name.EndsWith(' ')) { return $false }
    if ($Name.IndexOfAny([char[]]@('/', '\')) -ge 0) { return $false }
    if ($Name.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) { return $false }
    if ([System.IO.Path]::GetFileName($Name) -ne $Name) { return $false }
    return $true
}

function Test-BackupFileAccessible {
    param([string]$Path)
    $attempts = 5
    for ($i = 1; $i -le $attempts; $i++) {
        try {
            if (-not [System.IO.File]::Exists($Path)) { return $false }
            $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
            $fs.Dispose()
            return $true
        } catch {
            if ($i -lt $attempts) { Start-Sleep -Milliseconds 300 }
        }
    }
    return $false
}

function Copy-BackupFileToStaging {
    param(
        [string]$SourcePath,
        [string]$DestinationPath
    )
    $before = New-Object System.IO.FileInfo($SourcePath)
    if (-not $before.Exists) { throw 'TALLYSYNC_INCOMPLETE:Source file disappeared.' }
    $beforeLength = [long]$before.Length
    $beforeWriteUtc = $before.LastWriteTimeUtc

    $copiedBytes = [long]0
    $srcStream = $null
    $dstStream = $null
    try {
        # Allow a concurrent writer to modify the source while copying so the
        # post-copy size/timestamp checks can detect an in-progress Tally write.
        $shareMode = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $srcStream = [System.IO.File]::Open($SourcePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $shareMode)
        $dstStream = [System.IO.File]::Open($DestinationPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $buffer = New-Object byte[] 81920
        while (($read = $srcStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $dstStream.Write($buffer, 0, $read)
            $copiedBytes = $copiedBytes + [long]$read
        }
        $dstStream.Flush()
    } finally {
        if ($null -ne $dstStream) { $dstStream.Dispose() }
        if ($null -ne $srcStream) { $srcStream.Dispose() }
    }

    if ($copiedBytes -ne $beforeLength) {
        throw 'TALLYSYNC_INCOMPLETE:Source file changed during copy (byte count mismatch).'
    }
    $after = New-Object System.IO.FileInfo($SourcePath)
    $after.Refresh()
    if (-not $after.Exists -or [long]$after.Length -ne $beforeLength -or $after.LastWriteTimeUtc -ne $beforeWriteUtc) {
        throw 'TALLYSYNC_INCOMPLETE:Source file changed during copy.'
    }
    $stagedInfo = New-Object System.IO.FileInfo($DestinationPath)
    if ($stagedInfo.Length -ne $beforeLength) {
        throw 'TALLYSYNC_INCOMPLETE:Staged file size does not match source.'
    }
    $hash = Get-Sha256File -Path $DestinationPath
    return [ordered]@{
        name = [System.IO.Path]::GetFileName($SourcePath)
        size = [long]$beforeLength
        sha256 = $hash
    }
}

function Find-ChangedBackupSource {
    param(
        [string]$Outbox,
        [string[]]$Names,
        $Snapshots
    )
    foreach ($name in $Names) {
        $path = [System.IO.Path]::Combine($Outbox, $name)
        $info = New-Object System.IO.FileInfo($path)
        $info.Refresh()
        $snap = $Snapshots[$name.ToLowerInvariant()]
        if ($null -eq $snap) { return $path }
        if (-not $info.Exists -or [long]$info.Length -ne [long]$snap['Length'] -or $info.LastWriteTimeUtc -ne $snap['LastWriteTimeUtc']) {
            return $path
        }
    }
    return $null
}

function Resolve-ArchiveSetId {
    param(
        [string]$ArchiveRoot,
        [string]$BaseId
    )
    $candidate = $BaseId
    $suffix = 1
    while ([System.IO.Directory]::Exists([System.IO.Path]::Combine($ArchiveRoot, $candidate))) {
        $suffix = $suffix + 1
        $candidate = $BaseId + '_' + $suffix
    }
    return $candidate
}

function Remove-DirectorySafe {
    param([string]$Path)
    try {
        if ([System.IO.Directory]::Exists($Path)) {
            Remove-DirectoryTreeForce -Path $Path
        }
    } catch {
        try {
            if ([System.IO.Directory]::Exists($Path)) {
                [System.IO.Directory]::Delete($Path, $true)
            }
        } catch { }
    }
}

function Publish-StagingToArchive {
    param(
        [string]$StagingDir,
        [string]$ArchiveRoot,
        [string]$SetId
    )
    $destDir = [System.IO.Path]::Combine($ArchiveRoot, $SetId)
    if ([System.IO.Directory]::Exists($destDir)) {
        return $false
    }

    $srcRoot = [System.IO.Path]::GetPathRoot($StagingDir)
    $dstRoot = [System.IO.Path]::GetPathRoot($ArchiveRoot)
    $sameVolume = [string]::Equals($srcRoot, $dstRoot, [System.StringComparison]::OrdinalIgnoreCase)

    if ($sameVolume) {
        try {
            [System.IO.Directory]::Move($StagingDir, $destDir)
        } catch {
            # A concurrent publisher may have claimed this set ID first.
            if ([System.IO.Directory]::Exists($destDir)) { return $false }
            throw
        }
        return $true
    }

    $archiveTrimmed = $ArchiveRoot.TrimEnd([char[]]@('\', '/'))
    $archiveParent = [System.IO.Path]::GetDirectoryName($archiveTrimmed)
    if ([string]::IsNullOrEmpty($archiveParent)) { $archiveParent = $ArchiveRoot }
    $tempDir = [System.IO.Path]::Combine($archiveParent, ('.tallysync-publish-' + [Guid]::NewGuid().ToString('N')))
    try {
        [void][System.IO.Directory]::CreateDirectory($tempDir)
        foreach ($file in [System.IO.Directory]::GetFiles($StagingDir)) {
            $name = [System.IO.Path]::GetFileName($file)
            [System.IO.File]::Copy($file, [System.IO.Path]::Combine($tempDir, $name), $false)
        }
        if ([System.IO.Directory]::Exists($destDir)) {
            return $false
        }
        try {
            [System.IO.Directory]::Move($tempDir, $destDir)
        } catch {
            if ([System.IO.Directory]::Exists($destDir)) { return $false }
            throw
        }
    } finally {
        if ([System.IO.Directory]::Exists($tempDir)) { Remove-DirectorySafe -Path $tempDir }
    }
    return $true
}

function Test-PublishedArchiveSet {
    param(
        [string]$SetDir,
        $ExpectedManifest
    )
    $manifestPath = [System.IO.Path]::Combine($SetDir, 'manifest.json')
    if (-not [System.IO.File]::Exists($manifestPath)) {
        throw 'Published manifest.json is missing.'
    }
    $raw = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
    try {
        $m = $raw | ConvertFrom-Json
    } catch {
        throw ('Published manifest.json is not valid JSON: ' + $_.Exception.Message)
    }
    if ($null -eq $m -or $m -isnot [System.Management.Automation.PSCustomObject]) {
        throw 'Published manifest.json is not an object.'
    }
    $schemaProp = Get-ExactJsonProperty -Object $m -Name 'schemaVersion'
    if ($null -eq $schemaProp -or [int]$schemaProp.Value -ne 1) { throw 'Published manifest schemaVersion is not 1.' }
    $setIdProp = Get-ExactJsonProperty -Object $m -Name 'setId'
    if ($null -eq $setIdProp -or [string]$setIdProp.Value -cne [string]$ExpectedManifest['setId']) { throw 'Published manifest setId does not match.' }
    $machineProp = Get-ExactJsonProperty -Object $m -Name 'machineName'
    if ($null -eq $machineProp -or [string]$machineProp.Value -cne [string]$ExpectedManifest['machineName']) { throw 'Published manifest machineName does not match.' }
    $createdProp = Get-ExactJsonProperty -Object $m -Name 'createdUtc'
    if ($null -eq $createdProp -or [string]$createdProp.Value -cne [string]$ExpectedManifest['createdUtc']) { throw 'Published manifest createdUtc does not match.' }

    $basedProp = Get-ExactJsonProperty -Object $m -Name 'basedOnSetId'
    if ($null -eq $basedProp) { throw 'Published manifest basedOnSetId does not match.' }
    $expectedBased = $ExpectedManifest['basedOnSetId']
    if ($null -eq $expectedBased) {
        if ($null -ne $basedProp.Value) { throw 'Published manifest basedOnSetId should be null.' }
    } else {
        if ($null -eq $basedProp.Value -or [string]$basedProp.Value -cne [string]$expectedBased) {
            throw 'Published manifest basedOnSetId does not match.'
        }
    }

    $filesProp = Get-ExactJsonProperty -Object $m -Name 'files'
    if ($null -eq $filesProp -or $null -eq $filesProp.Value) {
        throw 'Published manifest file count does not match.'
    }
    $actualFiles = @($filesProp.Value)
    $expectedFiles = @($ExpectedManifest['files'])
    if ($actualFiles.Count -ne $expectedFiles.Count) {
        throw 'Published manifest file count does not match.'
    }
    for ($i = 0; $i -lt $expectedFiles.Count; $i++) {
        $exp = $expectedFiles[$i]
        $act = $actualFiles[$i]
        $expName = [string]$exp['name']
        $actNameProp = Get-ExactJsonProperty -Object $act -Name 'name'
        if ($null -eq $actNameProp) { throw ('Published manifest file name mismatch at index ' + $i) }
        $actName = [string]$actNameProp.Value
        if ($actName -cne $expName) { throw ('Published manifest file name mismatch at index ' + $i) }
        if (-not (Test-PlainFileName -Name $actName)) { throw ('Published manifest file name is not a plain filename: ' + $actName) }
        $actSizeProp = Get-ExactJsonProperty -Object $act -Name 'size'
        if ($null -eq $actSizeProp -or [long]$actSizeProp.Value -ne [long]$exp['size']) { throw ('Published manifest size mismatch for ' + $expName) }
        $actShaProp = Get-ExactJsonProperty -Object $act -Name 'sha256'
        if ($null -eq $actShaProp -or [string]$actShaProp.Value -cne [string]$exp['sha256']) { throw ('Published manifest hash mismatch for ' + $expName) }

        $filePath = [System.IO.Path]::Combine($SetDir, $expName)
        if (-not [System.IO.File]::Exists($filePath)) { throw ('Published file is missing: ' + $expName) }
        $info = New-Object System.IO.FileInfo($filePath)
        if ([long]$info.Length -ne [long]$exp['size']) { throw ('Published file size mismatch: ' + $expName) }
        $actualHash = Get-Sha256File -Path $filePath
        if (-not [string]::Equals($actualHash, [string]$exp['sha256'], [System.StringComparison]::OrdinalIgnoreCase)) {
            throw ('Published file hash mismatch: ' + $expName)
        }
    }
}

function New-DefaultState {
    return [ordered]@{
        schemaVersion = 1
        lastUploadedSetId = $null
        lastDownloadedSetId = $null
        baseline = $null
    }
}

function Read-TallyState {
    param([string]$StateDir)
    $statePath = [System.IO.Path]::Combine($StateDir, 'state.json')
    if (-not [System.IO.File]::Exists($statePath)) {
        return (New-DefaultState)
    }
    $raw = [System.IO.File]::ReadAllText($statePath, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'State file is empty.' }
    try {
        $obj = $raw | ConvertFrom-Json
    } catch {
        throw ('State file is not valid JSON: ' + $_.Exception.Message)
    }
    if ($null -eq $obj -or $obj -isnot [System.Management.Automation.PSCustomObject]) {
        throw 'State file is not a JSON object.'
    }
    $sv = Get-ExactJsonProperty -Object $obj -Name 'schemaVersion'
    if ($null -eq $sv -or [int]$sv.Value -ne 1) { throw 'Unsupported state schemaVersion.' }

    $state = New-DefaultState
    $lu = Get-ExactJsonProperty -Object $obj -Name 'lastUploadedSetId'
    if ($null -ne $lu -and $null -ne $lu.Value) { $state['lastUploadedSetId'] = [string]$lu.Value }
    $ld = Get-ExactJsonProperty -Object $obj -Name 'lastDownloadedSetId'
    if ($null -ne $ld -and $null -ne $ld.Value) { $state['lastDownloadedSetId'] = [string]$ld.Value }
    $b = Get-ExactJsonProperty -Object $obj -Name 'baseline'
    if ($null -ne $b -and $null -ne $b.Value) {
        $bo = $b.Value
        $bset = Get-ExactJsonProperty -Object $bo -Name 'setId'
        $bmach = Get-ExactJsonProperty -Object $bo -Name 'machineName'
        $bcreated = Get-ExactJsonProperty -Object $bo -Name 'createdUtc'
        $bfp = Get-ExactJsonProperty -Object $bo -Name 'contentFingerprint'
        if ($null -eq $bset -or $null -eq $bmach -or $null -eq $bcreated -or $null -eq $bfp) {
            throw 'State baseline is incomplete.'
        }
        $state['baseline'] = [ordered]@{
            setId = [string]$bset.Value
            machineName = [string]$bmach.Value
            createdUtc = [string]$bcreated.Value
            contentFingerprint = [string]$bfp.Value
        }
    }
    return $state
}

function Write-TallyState {
    param(
        [string]$StateDir,
        $State
    )
    if (-not [System.IO.Directory]::Exists($StateDir)) {
        [void][System.IO.Directory]::CreateDirectory($StateDir)
    }
    $statePath = [System.IO.Path]::Combine($StateDir, 'state.json')
    $json = $State | ConvertTo-Json -Depth 10
    $tmp = $statePath + '.tmp-' + [Guid]::NewGuid().ToString('N')
    try {
        [System.IO.File]::WriteAllText($tmp, $json, $script:Utf8NoBom)
        if ([System.IO.File]::Exists($statePath)) {
            try {
                [System.IO.File]::Replace($tmp, $statePath, $null)
            } catch {
                [System.IO.File]::Delete($statePath)
                [System.IO.File]::Move($tmp, $statePath)
            }
        } else {
            [System.IO.File]::Move($tmp, $statePath)
        }
    } catch {
        try {
            if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) }
        } catch { }
        throw
    }
}

function Get-DisplayNameForMachine {
    param([string]$MachineName)
    if ([string]::IsNullOrWhiteSpace($MachineName)) { return '' }
    $lower = $MachineName.Trim().ToLowerInvariant()
    return ([System.Globalization.CultureInfo]::InvariantCulture.TextInfo.ToTitleCase($lower))
}

function Format-IncompleteDownloadMessage {
    param([string]$MachineName)
    $display = Get-DisplayNameForMachine -MachineName $MachineName
    if ([string]::IsNullOrEmpty($display)) { return $script:MsgIncompleteNoSource }
    return ($script:MsgIncompleteWithSource -f $display)
}

function Format-LocalCreatedTime {
    param($CreatedUtcDto)
    return $CreatedUtcDto.LocalDateTime.ToString('d MMM yyyy h:mm tt', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Read-ArchiveManifest {
    param([string]$SetDir)
    $folderName = [System.IO.Path]::GetFileName($SetDir)
    $result = [pscustomobject]@{
        Valid = $false
        Error = ''
        FolderName = $folderName
        SetId = $null
        MachineName = $null
        CreatedUtcRaw = $null
        CreatedUtcUtc = $null
        Files = @()
    }
    $manifestPath = [System.IO.Path]::Combine($SetDir, 'manifest.json')
    if (-not [System.IO.File]::Exists($manifestPath)) {
        $result.Error = 'manifest.json is missing.'
        return $result
    }
    $raw = $null
    try {
        $raw = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
    } catch {
        $result.Error = 'manifest.json could not be read: ' + $_.Exception.Message
        return $result
    }
    if ([string]::IsNullOrWhiteSpace($raw)) {
        $result.Error = 'manifest.json is empty.'
        return $result
    }
    $m = $null
    try {
        $m = $raw | ConvertFrom-Json
    } catch {
        $result.Error = 'manifest.json is not valid JSON: ' + $_.Exception.Message
        return $result
    }
    if ($null -eq $m -or $m -isnot [System.Management.Automation.PSCustomObject]) {
        $result.Error = 'manifest.json is not a JSON object.'
        return $result
    }

    $machProp = Get-ExactJsonProperty -Object $m -Name 'machineName'
    if ($null -ne $machProp -and $machProp.Value -is [string] -and -not [string]::IsNullOrWhiteSpace($machProp.Value)) {
        $result.MachineName = $machProp.Value.Trim()
    }
    $sidProp = Get-ExactJsonProperty -Object $m -Name 'setId'
    if ($null -ne $sidProp -and $sidProp.Value -is [string] -and -not [string]::IsNullOrWhiteSpace($sidProp.Value)) {
        $result.SetId = $sidProp.Value
    }

    $svProp = Get-ExactJsonProperty -Object $m -Name 'schemaVersion'
    if ($null -eq $svProp -or $null -eq $svProp.Value) {
        $result.Error = 'manifest.json is missing schemaVersion.'
        return $result
    }
    $sv = 0
    try {
        if ($svProp.Value -is [string] -or $svProp.Value -is [bool]) { throw 'invalid schemaVersion' }
        $decSv = [decimal]$svProp.Value
        if ($decSv -ne [decimal]::Truncate($decSv)) { throw 'invalid schemaVersion' }
        $sv = [int]$decSv
    } catch {
        $result.Error = 'manifest.json schemaVersion is invalid.'
        return $result
    }
    if ($sv -ne 1) {
        $result.Error = 'Unsupported manifest schemaVersion: ' + [string]$svProp.Value
        return $result
    }

    if ($null -eq $sidProp -or $sidProp.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($sidProp.Value)) {
        $result.Error = 'manifest.json is missing setId.'
        return $result
    }
    $setId = $sidProp.Value
    if (-not [string]::Equals($setId, $folderName, [System.StringComparison]::Ordinal)) {
        $result.Error = ('manifest setId {0} does not match archive folder {1}.' -f $setId, $folderName)
        return $result
    }

    if ($null -eq $machProp -or $machProp.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($machProp.Value)) {
        $result.Error = 'manifest.json is missing machineName.'
        return $result
    }
    $machineRaw = [string]$machProp.Value
    if ($machineRaw -cnotmatch '^[a-z0-9][a-z0-9_-]*$') {
        $result.Error = ('manifest machineName is invalid: ' + $machineRaw)
        return $result
    }

    $createdProp = Get-ExactJsonProperty -Object $m -Name 'createdUtc'
    if ($null -eq $createdProp -or $createdProp.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($createdProp.Value)) {
        $result.Error = 'manifest.json is missing createdUtc.'
        return $result
    }
    $createdRaw = $createdProp.Value
    if ($createdRaw -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z$') {
        $result.Error = ('manifest createdUtc is not UTC ISO-8601 with Z: ' + $createdRaw)
        return $result
    }
    $createdDto = $null
    try {
        $createdDto = [System.DateTimeOffset]::Parse($createdRaw, [System.Globalization.CultureInfo]::InvariantCulture, ([System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal))
    } catch {
        $result.Error = ('manifest createdUtc is invalid: ' + $_.Exception.Message)
        return $result
    }

    $basedProp = Get-ExactJsonProperty -Object $m -Name 'basedOnSetId'
    if ($null -eq $basedProp) {
        $result.Error = 'manifest.json is missing basedOnSetId.'
        return $result
    }
    if ($null -ne $basedProp.Value) {
        if ($basedProp.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($basedProp.Value)) {
            $result.Error = 'manifest basedOnSetId must be a non-empty string or null.'
            return $result
        }
    }

    $filesProp = Get-ExactJsonProperty -Object $m -Name 'files'
    if ($null -eq $filesProp -or $null -eq $filesProp.Value -or $filesProp.Value -isnot [System.Array]) {
        $result.Error = 'manifest.json files must be a non-empty array.'
        return $result
    }
    $fileItems = @($filesProp.Value)
    if ($fileItems.Count -eq 0) {
        $result.Error = 'manifest.json lists no files.'
        return $result
    }

    $normFiles = New-Object System.Collections.ArrayList
    $seenNames = @{}
    foreach ($item in $fileItems) {
        if ($null -eq $item -or $item -isnot [System.Management.Automation.PSCustomObject]) {
            $result.Error = 'manifest files entry is not an object.'
            return $result
        }
        $nameProp = Get-ExactJsonProperty -Object $item -Name 'name'
        if ($null -eq $nameProp -or $nameProp.Value -isnot [string] -or [string]::IsNullOrEmpty($nameProp.Value)) {
            $result.Error = 'manifest file entry is missing name.'
            return $result
        }
        $fileName = $nameProp.Value
        if (-not (Test-PlainFileName -Name $fileName)) {
            $result.Error = ('manifest file name is not a plain filename: ' + $fileName)
            return $result
        }
        if ($fileName -ieq 'manifest.json') {
            $result.Error = 'manifest file list must not include manifest.json.'
            return $result
        }
        $nameKey = $fileName.ToLowerInvariant()
        if ($seenNames.ContainsKey($nameKey)) {
            $result.Error = ('manifest lists duplicate file name: ' + $fileName)
            return $result
        }
        $seenNames[$nameKey] = $true

        $sizeProp = Get-ExactJsonProperty -Object $item -Name 'size'
        if ($null -eq $sizeProp -or $null -eq $sizeProp.Value -or $sizeProp.Value -is [string] -or $sizeProp.Value -is [bool]) {
            $result.Error = ('manifest file entry has invalid size: ' + $fileName)
            return $result
        }
        $sizeLong = 0
        try {
            $decSize = [decimal]$sizeProp.Value
            if ($decSize -lt 0 -or $decSize -ne [decimal]::Truncate($decSize)) { throw 'invalid size' }
            $sizeLong = [long]$decSize
        } catch {
            $result.Error = ('manifest file entry has invalid size: ' + $fileName)
            return $result
        }

        $shaProp = Get-ExactJsonProperty -Object $item -Name 'sha256'
        if ($null -eq $shaProp -or $shaProp.Value -isnot [string]) {
            $result.Error = ('manifest file entry is missing sha256: ' + $fileName)
            return $result
        }
        $shaText = [string]$shaProp.Value
        if ($shaText -notmatch '^[0-9a-fA-F]{64}$') {
            $result.Error = ('manifest file entry has invalid sha256: ' + $fileName)
            return $result
        }

        [void]$normFiles.Add([ordered]@{
            name = $fileName
            size = $sizeLong
            sha256 = $shaText.ToLowerInvariant()
        })
    }

    $result.SetId = $setId
    $result.MachineName = $machineRaw
    $result.CreatedUtcRaw = $createdRaw
    $result.CreatedUtcUtc = $createdDto.ToUniversalTime()
    $result.Files = $normFiles.ToArray()
    $result.Valid = $true
    $result.Error = ''
    return $result
}

function Get-NewestReadableArchiveSet {
    param([string]$ArchiveRoot)
    if (-not [System.IO.Directory]::Exists($ArchiveRoot)) { return $null }
    $setDirs = [string[]]@([System.IO.Directory]::GetDirectories($ArchiveRoot))
    [Array]::Sort($setDirs, [System.StringComparer]::Ordinal)
    $best = $null
    foreach ($dir in $setDirs) {
        $parsed = $null
        try {
            $parsed = Read-ArchiveManifest -SetDir $dir
        } catch {
            continue
        }
        if ($null -eq $parsed -or -not $parsed.Valid) { continue }
        if ($null -eq $best) {
            $best = $parsed
            continue
        }
        $cmp = [DateTime]::Compare($parsed.CreatedUtcUtc.UtcDateTime, $best.CreatedUtcUtc.UtcDateTime)
        if ($cmp -gt 0 -or ($cmp -eq 0 -and [string]::CompareOrdinal([string]$parsed.SetId, [string]$best.SetId) -gt 0)) {
            $best = $parsed
        }
    }
    return $best
}

function Get-StaleUploadRefusal {
    param(
        [string]$ArchiveRoot,
        [string]$MachineName,
        $State
    )
    $newest = Get-NewestReadableArchiveSet -ArchiveRoot $ArchiveRoot
    if ($null -eq $newest) { return $null }

    if ([string]::Equals([string]$newest.MachineName, $MachineName, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }

    $baseline = $null
    if ($null -ne $State) { $baseline = $State['baseline'] }

    $newestFp = Get-ContentFingerprint -Files @($newest.Files)
    $newestSetId = [string]$newest.SetId
    $newestCreatedRaw = [string]$newest.CreatedUtcRaw

    if ($null -ne $baseline) {
        $baselineSetId = [string]$baseline['setId']
        $baselineMachine = [string]$baseline['machineName']
        $baselineCreatedRaw = [string]$baseline['createdUtc']
        $baselineFp = [string]$baseline['contentFingerprint']

        $baselineCreatedUtc = $null
        try {
            $baselineCreatedUtc = [DateTimeOffset]::Parse($baselineCreatedRaw, [System.Globalization.CultureInfo]::InvariantCulture, ([System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal)).UtcDateTime
        } catch {
            $baselineCreatedUtc = $null
        }
        if ($null -ne $baselineCreatedUtc) {
            $cmp = [DateTime]::Compare($newest.CreatedUtcUtc.UtcDateTime, $baselineCreatedUtc)
            if ($cmp -le 0) { return $null }
        }
        if (-not [string]::IsNullOrEmpty($baselineFp) -and [string]::Equals($newestFp, $baselineFp, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $null
        }

        $display = Get-DisplayNameForMachine -MachineName ([string]$newest.MachineName)
        $message = $script:MsgStaleUpload -f $display
        $detail = 'Newest archive set {0} from {1} created {2} (fingerprint {3}) is newer than local baseline set {4} from {5} created {6} (fingerprint {7}) with different content.' -f $newestSetId, [string]$newest.MachineName, $newestCreatedRaw, $newestFp, $baselineSetId, $baselineMachine, $baselineCreatedRaw, $baselineFp
        return (New-TallyResult 'refusal' 1 $message $newestSetId $detail)
    }

    $display = Get-DisplayNameForMachine -MachineName ([string]$newest.MachineName)
    $message = $script:MsgStaleUpload -f $display
    $detail = 'Newest archive set {0} from {1} created {2} (fingerprint {3}); local baseline is absent.' -f $newestSetId, [string]$newest.MachineName, $newestCreatedRaw, $newestFp
    return (New-TallyResult 'refusal' 1 $message $newestSetId $detail)
}

function Get-LockedRestoreFile {
    param([string]$RestoreDir)
    if (-not [System.IO.Directory]::Exists($RestoreDir)) { return $null }
    $files = @([System.IO.Directory]::GetFiles($RestoreDir, '*', [System.IO.SearchOption]::AllDirectories))
    foreach ($file in $files) {
        $fs = $null
        try {
            $fs = [System.IO.File]::Open($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
        } catch {
            return $file
        } finally {
            if ($null -ne $fs) { $fs.Dispose() }
        }
    }
    return $null
}

function Remove-FileForce {
    param([string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { return }
    try {
        $attrs = [System.IO.File]::GetAttributes($Path)
        $readOnlyBit = [int][System.IO.FileAttributes]::ReadOnly
        if (([int]$attrs -band $readOnlyBit) -ne 0) {
            $newAttrs = [System.IO.FileAttributes]([int]$attrs -band (-bnot $readOnlyBit))
            [System.IO.File]::SetAttributes($Path, $newAttrs)
        }
    } catch { }
    [System.IO.File]::Delete($Path)
}

function Remove-DirectoryTreeForce {
    param([string]$Path)
    if (-not [System.IO.Directory]::Exists($Path)) { return }
    foreach ($file in @([System.IO.Directory]::GetFiles($Path))) {
        Remove-FileForce -Path $file
    }
    foreach ($sub in @([System.IO.Directory]::GetDirectories($Path))) {
        Remove-DirectoryTreeForce -Path $sub
    }
    [System.IO.Directory]::Delete($Path, $false)
}

function Clear-DirectoryContents {
    param([string]$Path)
    if (-not [System.IO.Directory]::Exists($Path)) { return }
    foreach ($file in @([System.IO.Directory]::GetFiles($Path))) {
        Remove-FileForce -Path $file
    }
    foreach ($sub in @([System.IO.Directory]::GetDirectories($Path))) {
        Remove-DirectoryTreeForce -Path $sub
    }
}

function Copy-DirectoryTree {
    param(
        [string]$SourceDir,
        [string]$DestinationDir
    )
    if (-not [System.IO.Directory]::Exists($DestinationDir)) {
        [void][System.IO.Directory]::CreateDirectory($DestinationDir)
    }
    foreach ($file in @([System.IO.Directory]::GetFiles($SourceDir))) {
        $name = [System.IO.Path]::GetFileName($file)
        [System.IO.File]::Copy($file, [System.IO.Path]::Combine($DestinationDir, $name), $true)
    }
    foreach ($sub in @([System.IO.Directory]::GetDirectories($SourceDir))) {
        $name = [System.IO.Path]::GetFileName($sub)
        Copy-DirectoryTree -SourceDir $sub -DestinationDir ([System.IO.Path]::Combine($DestinationDir, $name))
    }
}

function Test-RestoreSetExact {
    param(
        [string]$RestoreDir,
        $Files
    )
    if (-not [System.IO.Directory]::Exists($RestoreDir)) { return $false }
    $expected = @{}
    foreach ($f in @($Files)) {
        $expected[([string]$f['name']).ToLowerInvariant()] = $f
    }
    $entries = @([System.IO.Directory]::GetFileSystemEntries($RestoreDir))
    if ($entries.Count -ne $expected.Count) { return $false }
    foreach ($entry in $entries) {
        if ([System.IO.Directory]::Exists($entry)) { return $false }
        $name = [System.IO.Path]::GetFileName($entry)
        $key = $name.ToLowerInvariant()
        if (-not $expected.ContainsKey($key)) { return $false }
        $f = $expected[$key]
        if ($name -cne [string]$f['name']) { return $false }
        $info = New-Object System.IO.FileInfo($entry)
        if ([long]$info.Length -ne [long]$f['size']) { return $false }
        $hash = Get-Sha256File -Path $entry
        if (-not [string]::Equals($hash, [string]$f['sha256'], [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    return $true
}

function Restore-PreviousRestoreContents {
    param(
        [string]$RestoreDir,
        [string]$RollbackDir,
        [bool]$HadExisting
    )
    if ($HadExisting) {
        if (-not [System.IO.Directory]::Exists($RollbackDir)) {
            throw 'Rollback copy of the previous restore folder is missing.'
        }
        if (-not [System.IO.Directory]::Exists($RestoreDir)) {
            [void][System.IO.Directory]::CreateDirectory($RestoreDir)
        }
        Clear-DirectoryContents -Path $RestoreDir
        Copy-DirectoryTree -SourceDir $RollbackDir -DestinationDir $RestoreDir
    } else {
        if ([System.IO.Directory]::Exists($RestoreDir)) {
            Remove-DirectoryTreeForce -Path $RestoreDir
        }
    }
}

function Invoke-Download {
    param($Config)

    $archive = [string]$Config['dropboxArchiveDir']
    $restoreDir = [string]$Config['restoreDir']
    $workDir = [string]$Config['workDir']
    $stateDir = [string]$Config['stateDir']

    if (-not [System.IO.Directory]::Exists($archive)) {
        return (New-TallyResult 'refusal' 1 $script:MsgDropboxMissing $null 'Archive folder does not exist.')
    }

    $setDirs = [string[]]@([System.IO.Directory]::GetDirectories($archive))
    [Array]::Sort($setDirs, [System.StringComparer]::Ordinal)

    $best = $null
    $invalid = $null
    foreach ($dir in $setDirs) {
        $manifestPath = [System.IO.Path]::Combine($dir, 'manifest.json')
        if (-not [System.IO.File]::Exists($manifestPath)) { continue }
        $parsed = Read-ArchiveManifest -SetDir $dir
        if (-not $parsed.Valid) {
            $invalid = $parsed
            break
        }
        if ($null -eq $best) {
            $best = $parsed
        } else {
            $cmp = [DateTime]::Compare($parsed.CreatedUtcUtc.UtcDateTime, $best.CreatedUtcUtc.UtcDateTime)
            if ($cmp -gt 0 -or ($cmp -eq 0 -and [string]::CompareOrdinal([string]$parsed.SetId, [string]$best.SetId) -gt 0)) {
                $best = $parsed
            }
        }
    }

    if ($null -ne $invalid) {
        $invalidSid = $invalid.SetId
        $msg = Format-IncompleteDownloadMessage -MachineName $invalid.MachineName
        return (New-TallyResult 'refusal' 1 $msg $invalidSid ('Manifest invalid in archive folder ' + $invalid.FolderName + ': ' + $invalid.Error))
    }

    if ($null -eq $best) {
        return (New-TallyResult 'refusal' 1 $script:MsgNoDropboxBackups $null 'No archive folder contained manifest.json.')
    }

    $setId = [string]$best.SetId
    $script:CurrentSetId = $setId
    $sourceMachine = [string]$best.MachineName
    $sourceDisplay = Get-DisplayNameForMachine -MachineName $sourceMachine
    $files = @($best.Files)
    $setDir = [System.IO.Path]::Combine($archive, [string]$best.FolderName)

    foreach ($f in $files) {
        $fileName = [string]$f['name']
        $problem = $null
        if (-not (Test-PlainFileName -Name $fileName) -or $fileName -ieq 'manifest.json') {
            $problem = ('Listed file name is not a plain backup filename: ' + $fileName)
        } else {
            $filePath = [System.IO.Path]::Combine($setDir, $fileName)
            if (-not [System.IO.File]::Exists($filePath)) {
                $problem = ('Listed file is missing: ' + $fileName)
            } else {
                try {
                    $info = New-Object System.IO.FileInfo($filePath)
                    if ([long]$info.Length -ne [long]$f['size']) {
                        $problem = ('Listed file size mismatch: {0} (expected {1}, got {2})' -f $fileName, [string]$f['size'], [string]$info.Length)
                    } else {
                        $hash = Get-Sha256File -Path $filePath
                        if (-not [string]::Equals($hash, [string]$f['sha256'], [System.StringComparison]::OrdinalIgnoreCase)) {
                            $problem = ('Listed file hash mismatch: ' + $fileName)
                        }
                    }
                } catch {
                    $problem = ('Listed file could not be read: {0} :: {1}' -f $fileName, $_.Exception.Message)
                }
            }
        }
        if ($null -ne $problem) {
            $msg = Format-IncompleteDownloadMessage -MachineName $sourceMachine
            return (New-TallyResult 'refusal' 1 $msg $setId ($problem + ' in set ' + $setId))
        }
    }

    $lockedFile = Get-LockedRestoreFile -RestoreDir $restoreDir
    if ($null -ne $lockedFile) {
        return (New-TallyResult 'refusal' 1 $script:MsgCloseTally $setId ('Restore file is locked: ' + $lockedFile))
    }

    $state = $null
    try {
        $state = Read-TallyState -StateDir $stateDir
    } catch {
        return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('State read failed: ' + $_.Exception.ToString()))
    }

    $fingerprint = Get-ContentFingerprint -Files $files

    try {
        if (-not [System.IO.Directory]::Exists($workDir)) {
            [void][System.IO.Directory]::CreateDirectory($workDir)
        }
    } catch {
        return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Could not create work folder: ' + $_.Exception.ToString()))
    }

    $stagingDir = [System.IO.Path]::Combine($workDir, 'restore.new')
    $rollbackDir = [System.IO.Path]::Combine($workDir, ('restore-old-' + [Guid]::NewGuid().ToString('N')))
    $keepRollback = $false

    try {
        try {
            if ([System.IO.Directory]::Exists($stagingDir)) { Remove-DirectoryTreeForce -Path $stagingDir }
            if ([System.IO.File]::Exists($stagingDir)) { Remove-FileForce -Path $stagingDir }
            [void][System.IO.Directory]::CreateDirectory($stagingDir)
        } catch {
            return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Could not prepare restore staging folder: ' + $_.Exception.ToString()))
        }

        foreach ($f in $files) {
            $fileName = [string]$f['name']
            $srcPath = [System.IO.Path]::Combine($setDir, $fileName)
            $dstPath = [System.IO.Path]::Combine($stagingDir, $fileName)
            try {
                [System.IO.File]::Copy($srcPath, $dstPath, $false)
            } catch {
                $copyError = $_.Exception
                $copyMismatch = $null
                try {
                    $srcInfo = New-Object System.IO.FileInfo($srcPath)
                    $srcInfo.Refresh()
                    if (-not $srcInfo.Exists) {
                        $copyMismatch = ('Archive file disappeared before staging: ' + $fileName)
                    } elseif ([long]$srcInfo.Length -ne [long]$f['size']) {
                        $copyMismatch = ('Archive file size changed before staging: {0} (expected {1}, got {2})' -f $fileName, [string]$f['size'], [string]$srcInfo.Length)
                    } else {
                        $srcHash = Get-Sha256File -Path $srcPath
                        if (-not [string]::Equals($srcHash, [string]$f['sha256'], [System.StringComparison]::OrdinalIgnoreCase)) {
                            $copyMismatch = ('Archive file hash changed before staging: ' + $fileName)
                        }
                    }
                } catch {
                    $copyMismatch = $null
                }
                if ($null -ne $copyMismatch) {
                    $msg = Format-IncompleteDownloadMessage -MachineName $sourceMachine
                    return (New-TallyResult 'refusal' 1 $msg $setId ($copyMismatch + ' in set ' + $setId + '; copy error: ' + $copyError.Message))
                }
                return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Could not stage archive file ' + $fileName + ': ' + $copyError.ToString()))
            }
        }

        foreach ($f in $files) {
            $fileName = [string]$f['name']
            $dstPath = [System.IO.Path]::Combine($stagingDir, $fileName)
            $problem = $null
            $technical = $null
            if (-not [System.IO.File]::Exists($dstPath)) {
                $problem = ('Staged file is missing: ' + $fileName)
            } else {
                try {
                    $stagedInfo = New-Object System.IO.FileInfo($dstPath)
                    if ([long]$stagedInfo.Length -ne [long]$f['size']) {
                        $problem = ('Staged file size mismatch: ' + $fileName)
                    } else {
                        $stagedHash = Get-Sha256File -Path $dstPath
                        if (-not [string]::Equals($stagedHash, [string]$f['sha256'], [System.StringComparison]::OrdinalIgnoreCase)) {
                            $problem = ('Staged file hash mismatch: ' + $fileName)
                        }
                    }
                } catch {
                    if (-not [System.IO.File]::Exists($dstPath)) {
                        $problem = ('Staged file disappeared during verification: ' + $fileName)
                    } else {
                        $technical = ('Staged file could not be verified: {0} :: {1}' -f $fileName, $_.Exception.ToString())
                    }
                }
            }
            if ($null -ne $problem) {
                $msg = Format-IncompleteDownloadMessage -MachineName $sourceMachine
                return (New-TallyResult 'refusal' 1 $msg $setId ($problem + ' in set ' + $setId))
            }
            if ($null -ne $technical) {
                return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId $technical)
            }
        }

        $parent = [System.IO.Path]::GetDirectoryName($restoreDir)
        if (-not [string]::IsNullOrEmpty($parent) -and -not [System.IO.Directory]::Exists($parent)) {
            try {
                [void][System.IO.Directory]::CreateDirectory($parent)
            } catch {
                return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Could not create restore parent folder: ' + $_.Exception.ToString()))
            }
        }

        $hadExisting = [System.IO.Directory]::Exists($restoreDir)
        $oldMovedToRollback = $false
        $fallbackNeeded = $false
        $restoreModified = $false
        $swapError = ''
        $swapSucceeded = $false

        if ($hadExisting) {
            try {
                [System.IO.Directory]::Move($restoreDir, $rollbackDir)
                $oldMovedToRollback = $true
                $restoreModified = $true
            } catch {
                $fallbackNeeded = $true
                $swapError = 'Could not rename existing restore folder aside: ' + $_.Exception.Message
            }
        }

        if (-not $fallbackNeeded) {
            try {
                [System.IO.Directory]::Move($stagingDir, $restoreDir)
                $restoreModified = $true
            } catch {
                $fallbackNeeded = $true
                $swapError = 'Could not rename staged restore folder into place: ' + $_.Exception.Message
            }
        }

        if (-not $fallbackNeeded) {
            $verifyOk = $false
            $verifyError = ''
            try {
                $verifyOk = Test-RestoreSetExact -RestoreDir $restoreDir -Files $files
                if (-not $verifyOk) { $verifyError = 'Final restore folder verification failed.' }
            } catch {
                $verifyError = 'Final restore verification error: ' + $_.Exception.Message
            }
            if ($verifyOk) {
                $swapSucceeded = $true
            } else {
                $swapError = $verifyError
                try {
                    Restore-PreviousRestoreContents -RestoreDir $restoreDir -RollbackDir $rollbackDir -HadExisting $hadExisting
                } catch {
                    $keepRollback = $true
                    $swapError = $swapError + '; rollback failed: ' + $_.Exception.Message
                }
            }
        } else {
            $snapshotOk = $true
            if ($hadExisting -and -not $oldMovedToRollback) {
                try {
                    if ([System.IO.Directory]::Exists($rollbackDir)) { Remove-DirectoryTreeForce -Path $rollbackDir }
                    [void][System.IO.Directory]::CreateDirectory($rollbackDir)
                    Copy-DirectoryTree -SourceDir $restoreDir -DestinationDir $rollbackDir
                } catch {
                    $snapshotOk = $false
                    $swapError = $swapError + '; could not snapshot existing restore folder: ' + $_.Exception.Message
                }
            }
            if ($snapshotOk) {
                try {
                    if ($oldMovedToRollback) {
                        if ([System.IO.Directory]::Exists($restoreDir)) { Remove-DirectoryTreeForce -Path $restoreDir }
                        [void][System.IO.Directory]::CreateDirectory($restoreDir)
                        $restoreModified = $true
                    } elseif ([System.IO.Directory]::Exists($restoreDir)) {
                        $restoreModified = $true
                        Clear-DirectoryContents -Path $restoreDir
                    } else {
                        [void][System.IO.Directory]::CreateDirectory($restoreDir)
                        $restoreModified = $true
                    }
                    Copy-DirectoryTree -SourceDir $stagingDir -DestinationDir $restoreDir
                    $verifyOk = $false
                    try {
                        $verifyOk = Test-RestoreSetExact -RestoreDir $restoreDir -Files $files
                    } catch {
                        $swapError = $swapError + '; verify error: ' + $_.Exception.Message
                    }
                    if ($verifyOk) {
                        $swapSucceeded = $true
                    } else {
                        if ([string]::IsNullOrEmpty($swapError)) {
                            $swapError = 'Final restore folder verification failed after copy.'
                        } else {
                            $swapError = $swapError + '; final restore folder verification failed after copy.'
                        }
                    }
                } catch {
                    $swapError = $swapError + '; clear-and-copy failed: ' + $_.Exception.Message
                }
            }
            if (-not $swapSucceeded -and $restoreModified) {
                try {
                    Restore-PreviousRestoreContents -RestoreDir $restoreDir -RollbackDir $rollbackDir -HadExisting $hadExisting
                } catch {
                    $keepRollback = $true
                    $swapError = $swapError + '; rollback failed: ' + $_.Exception.Message
                }
            }
        }

        if (-not $swapSucceeded) {
            return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Restore swap failed: ' + $swapError))
        }

        $newBaseline = [ordered]@{
            setId = $setId
            machineName = $sourceMachine
            createdUtc = [string]$best.CreatedUtcRaw
            contentFingerprint = $fingerprint
        }
        $newState = [ordered]@{
            schemaVersion = 1
            lastUploadedSetId = $state['lastUploadedSetId']
            lastDownloadedSetId = $setId
            baseline = $newBaseline
        }
        try {
            Write-TallyState -StateDir $stateDir -State $newState
        } catch {
            $stateErrMessage = $_.Exception.Message
            $stateErrDetail = $_.Exception.ToString()
            $rbErr = $null
            try {
                Restore-PreviousRestoreContents -RestoreDir $restoreDir -RollbackDir $rollbackDir -HadExisting $hadExisting
            } catch {
                $rbErr = $_.Exception.Message
                $keepRollback = $true
            }
            $failureDetail = 'State update failed: ' + $stateErrMessage + ' :: ' + $stateErrDetail
            if ($null -ne $rbErr) { $failureDetail = $failureDetail + '; restore rollback failed: ' + $rbErr }
            return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId $failureDetail)
        }

        $localTimeText = Format-LocalCreatedTime -CreatedUtcDto $best.CreatedUtcUtc
        $successMessage = $script:MsgDownloadSuccess -f $sourceDisplay, $setId, $localTimeText
        return (New-TallyResult 'success' 0 $successMessage $setId '')
    } finally {
        if ([System.IO.Directory]::Exists($stagingDir)) {
            try { Remove-DirectoryTreeForce -Path $stagingDir } catch { }
        }
        if (-not $keepRollback -and [System.IO.Directory]::Exists($rollbackDir)) {
            try { Remove-DirectoryTreeForce -Path $rollbackDir } catch { }
        }
    }
}

function Invoke-Upload {
    param($Config)

    $outbox = [string]$Config['backupOutboxDir']
    $archive = [string]$Config['dropboxArchiveDir']
    $workDir = [string]$Config['workDir']
    $stateDir = [string]$Config['stateDir']
    $machine = [string]$Config['machineName']
    $display = [string]$Config['displayName']

    if (-not [System.IO.Directory]::Exists($outbox)) {
        $msg = $script:MsgMissingOutbox -f $outbox
        return (New-TallyResult 'refusal' 1 $msg $null 'Outbox folder does not exist.')
    }
    if (-not [System.IO.Directory]::Exists($archive)) {
        return (New-TallyResult 'refusal' 1 $script:MsgDropboxMissing $null 'Archive folder does not exist.')
    }

    $candidateNames = New-Object System.Collections.ArrayList
    $allFiles = [System.IO.Directory]::GetFiles($outbox)
    foreach ($fullPath in $allFiles) {
        $name = [System.IO.Path]::GetFileName($fullPath)
        if ($name -match '^(?i:TBK900.*\.0.*)$') {
            [void]$candidateNames.Add($name)
        }
    }
    $namesArray = [string[]]$candidateNames.ToArray([string])
    [Array]::Sort($namesArray, [System.StringComparer]::OrdinalIgnoreCase)

    if ($namesArray.Count -eq 0) {
        return (New-TallyResult 'refusal' 1 $script:MsgNoBackup $null 'No files matched TBK900*.0* in outbox.')
    }

    foreach ($name in $namesArray) {
        $path = [System.IO.Path]::Combine($outbox, $name)
        if (-not (Test-BackupFileAccessible -Path $path)) {
            return (New-TallyResult 'refusal' 1 $script:MsgLocked $null ('Backup file is locked or unreadable: ' + $path))
        }
    }

    $state = Read-TallyState -StateDir $stateDir

    $staleRefusal = Get-StaleUploadRefusal -ArchiveRoot $archive -MachineName $machine -State $state
    if ($null -ne $staleRefusal) {
        return $staleRefusal
    }

    $basedOn = $null
    if ($null -ne $state['baseline']) {
        $baselineId = [string]$state['baseline']['setId']
        if (-not [string]::IsNullOrEmpty($baselineId)) { $basedOn = $baselineId }
    }

    if (-not [System.IO.Directory]::Exists($workDir)) {
        [void][System.IO.Directory]::CreateDirectory($workDir)
    }
    $stagingDir = [System.IO.Path]::Combine($workDir, ('stage-' + [Guid]::NewGuid().ToString('N')))
    [void][System.IO.Directory]::CreateDirectory($stagingDir)

    try {
        $initialSnapshots = @{}
        foreach ($name in $namesArray) {
            $src = [System.IO.Path]::Combine($outbox, $name)
            $srcInfo = New-Object System.IO.FileInfo($src)
            if (-not $srcInfo.Exists) {
                return (New-TallyResult 'refusal' 1 $script:MsgLocked $null ('Backup file disappeared before copy: ' + $src))
            }
            $initialSnapshots[$name.ToLowerInvariant()] = @{
                Length = [long]$srcInfo.Length
                LastWriteTimeUtc = $srcInfo.LastWriteTimeUtc
            }
        }

        $fileEntries = New-Object System.Collections.ArrayList
        foreach ($name in $namesArray) {
            $src = [System.IO.Path]::Combine($outbox, $name)
            $dst = [System.IO.Path]::Combine($stagingDir, $name)
            try {
                $entry = Copy-BackupFileToStaging -SourcePath $src -DestinationPath $dst
            } catch {
                $emsg = $_.Exception.Message
                $ex = $_.Exception
                if ($emsg -like 'TALLYSYNC_INCOMPLETE:*' -or $ex -is [System.IO.IOException] -or $ex -is [System.UnauthorizedAccessException]) {
                    return (New-TallyResult 'refusal' 1 $script:MsgLocked $null ('Backup file could not be copied completely: ' + $src + ' :: ' + $emsg))
                }
                throw
            }
            [void]$fileEntries.Add($entry)
        }

        $changedSource = Find-ChangedBackupSource -Outbox $outbox -Names $namesArray -Snapshots $initialSnapshots
        if (-not [string]::IsNullOrEmpty($changedSource)) {
            return (New-TallyResult 'refusal' 1 $script:MsgLocked $null ('Backup file changed while staging: ' + $changedSource))
        }

        $fileArray = $fileEntries.ToArray()
        $fingerprint = Get-ContentFingerprint -Files $fileArray

        $nowLocal = Get-Date
        $baseId = $nowLocal.ToString('yyyy-MM-dd_HHmmss', [System.Globalization.CultureInfo]::InvariantCulture) + '_' + $machine
        $createdUtc = $nowLocal.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture)
        $manifestPath = [System.IO.Path]::Combine($stagingDir, 'manifest.json')

        $setId = $null
        $destDir = $null
        $publishedManifest = $null
        $published = $false
        $publishAttempts = 0
        while (-not $published) {
            $publishAttempts = $publishAttempts + 1
            if ($publishAttempts -gt 1000) {
                return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId 'Could not allocate a unique archive set ID.')
            }

            $setId = Resolve-ArchiveSetId -ArchiveRoot $archive -BaseId $baseId
            $script:CurrentSetId = $setId

            $changedSource = Find-ChangedBackupSource -Outbox $outbox -Names $namesArray -Snapshots $initialSnapshots
            if (-not [string]::IsNullOrEmpty($changedSource)) {
                return (New-TallyResult 'refusal' 1 $script:MsgLocked $setId ('Backup file changed before publish: ' + $changedSource))
            }

            $manifest = [ordered]@{
                schemaVersion = 1
                setId = $setId
                machineName = $machine
                createdUtc = $createdUtc
                basedOnSetId = $basedOn
                files = $fileArray
            }
            $manifestJson = $manifest | ConvertTo-Json -Depth 10
            [System.IO.File]::WriteAllText($manifestPath, $manifestJson, $script:Utf8NoBom)

            $destDir = [System.IO.Path]::Combine($archive, $setId)
            try {
                $publishOk = Publish-StagingToArchive -StagingDir $stagingDir -ArchiveRoot $archive -SetId $setId
            } catch {
                return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Publish failed: ' + $_.Exception.ToString()))
            }
            if ($publishOk) {
                $publishedManifest = $manifest
                $published = $true
            }
        }

        $verifyError = $null
        try {
            Test-PublishedArchiveSet -SetDir $destDir -ExpectedManifest $publishedManifest
        } catch {
            $verifyError = $_.Exception.Message
        }
        if ($null -ne $verifyError) {
            Remove-DirectorySafe -Path $destDir
            return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('Destination verification failed: ' + $verifyError))
        }

        try {
            $newBaseline = [ordered]@{
                setId = $setId
                machineName = $machine
                createdUtc = $createdUtc
                contentFingerprint = $fingerprint
            }
            $newState = [ordered]@{
                schemaVersion = 1
                lastUploadedSetId = $setId
                lastDownloadedSetId = $state['lastDownloadedSetId']
                baseline = $newBaseline
            }
            Write-TallyState -StateDir $stateDir -State $newState
        } catch {
            return (New-TallyResult 'failure' 1 $script:MsgGeneric $setId ('State update failed: ' + $_.Exception.ToString()))
        }

        $cleanupErrors = New-Object System.Collections.ArrayList
        foreach ($entry in $fileArray) {
            $uploadedName = [string]$entry['name']
            $outboxFile = [System.IO.Path]::Combine($outbox, $uploadedName)
            try {
                if ([System.IO.File]::Exists($outboxFile)) {
                    [System.IO.File]::Delete($outboxFile)
                }
            } catch {
                [void]$cleanupErrors.Add($uploadedName + ': ' + $_.Exception.ToString())
            }
        }
        if ($cleanupErrors.Count -gt 0) {
            return (New-TallyResult 'failure' 1 $script:MsgCleanupWarning $setId ('Outbox cleanup failed: ' + ($cleanupErrors -join '; ')))
        }

        $successMessage = $script:MsgUploadSuccess -f $display, $setId
        return (New-TallyResult 'success' 0 $successMessage $setId '')
    } finally {
        if ([System.IO.Directory]::Exists($stagingDir)) {
            Remove-DirectorySafe -Path $stagingDir
        }
    }
}

$exitCode = 1
$finalMessage = $script:MsgGeneric
$outcome = 'failure'
$finalSetId = $null
$detail = ''
$logDir = $null
$machineName = ''
$operationForLog = ''
$shouldLog = $false
$runLockStream = $null

try {
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $script:DefaultConfigPath }

    $config = $null
    $configOk = $false
    try {
        $config = Read-TallyConfig -Path $ConfigPath
        $configOk = $true
    } catch {
        $configOk = $false
    }

    if (-not $configOk) {
        [Console]::Out.WriteLine($script:MsgNotSetup)
        exit 1
    }

    $logDir = [string]$config['logDir']
    $machineName = [string]$config['machineName']
    $operationForLog = $Operation
    if ($Operation -ieq 'Upload') { $operationForLog = 'Upload' }
    elseif ($Operation -ieq 'Download') { $operationForLog = 'Download' }
    elseif ([string]::IsNullOrWhiteSpace($operationForLog)) { $operationForLog = 'Unknown' }
    $shouldLog = $true

    $lockStateDir = [string]$config['stateDir']
    $runLock = Enter-TallyRunLock -StateDir $lockStateDir
    if (-not $runLock.Acquired) {
        $finalMessage = $script:MsgAlreadyRunning
        $exitCode = 1
        $outcome = 'refusal'
        $finalSetId = $null
        $detail = $runLock.Detail
    } else {
        $runLockStream = $runLock.Stream
        if ($Operation -ieq 'Upload') {
            $result = $null
            try {
                $result = Invoke-Upload -Config $config
            } catch {
                $result = New-TallyResult 'failure' 1 $script:MsgGeneric $script:CurrentSetId ('Unexpected error: ' + $_.Exception.ToString())
            }
            if ($null -eq $result) {
                $result = New-TallyResult 'failure' 1 $script:MsgGeneric $script:CurrentSetId 'Upload returned no result.'
            }
            $finalMessage = $result.Message
            $exitCode = $result.ExitCode
            $outcome = $result.Outcome
            $finalSetId = $result.SetId
            $detail = $result.Detail
        } elseif ($Operation -ieq 'Download') {
            $script:CurrentSetId = $null
            $result = $null
            try {
                $result = Invoke-Download -Config $config
            } catch {
                $result = New-TallyResult 'failure' 1 $script:MsgGeneric $script:CurrentSetId ('Unexpected error: ' + $_.Exception.ToString())
            }
            if ($null -eq $result) {
                $result = New-TallyResult 'failure' 1 $script:MsgGeneric $script:CurrentSetId 'Download returned no result.'
            }
            $finalMessage = $result.Message
            $exitCode = $result.ExitCode
            $outcome = $result.Outcome
            $finalSetId = $result.SetId
            $detail = $result.Detail
        } else {
            $finalMessage = $script:MsgGeneric
            $exitCode = 1
            $outcome = 'failure'
            $finalSetId = $null
            $detail = 'Unknown or missing operation: ' + [string]$Operation
        }
    }
} catch {
    $finalMessage = $script:MsgGeneric
    $exitCode = 1
    $outcome = 'failure'
    if ([string]::IsNullOrEmpty($detail)) {
        $detail = 'Unhandled error: ' + $_.Exception.ToString()
    }
}

try {
    if ($shouldLog) {
        Add-TallyLog -LogDir $logDir -MachineName $machineName -Operation $operationForLog -Outcome $outcome -SetId $finalSetId -Message $finalMessage -Detail $detail
    }
    [Console]::Out.WriteLine($finalMessage)
} finally {
    if ($null -ne $runLockStream) {
        try { $runLockStream.Dispose() } catch { }
    }
}
exit $exitCode
