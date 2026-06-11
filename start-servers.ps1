param(
  [switch]$SelfTest,
  [switch]$RestartNow,
  [switch]$StopOnly,
  [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$serverBat = Join-Path $root 'start-ama.bat'
$siteUrl = 'http://localhost:3001'
$healthUrl = "$siteUrl/api/health"

function Test-AmaServer {
  try {
    $response = Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec 2
    return $response.StatusCode -ge 200 -and $response.StatusCode -lt 500
  } catch {
    return $false
  }
}

function Start-AmaServer {
  if (!(Test-Path -LiteralPath $serverBat)) {
    throw "Launcher file was not found: $serverBat"
  }

  if (Test-AmaServer) {
    return 'already-running'
  }

  Start-Process -FilePath $serverBat -WorkingDirectory $root
  return 'started'
}

function Add-ProcessTreeIds {
  param(
    [System.Collections.Generic.HashSet[int]]$Ids,
    [int]$ProcessId,
    [object[]]$Snapshot
  )

  if ($ProcessId -le 0) {
    return
  }

  [void]$Ids.Add($ProcessId)

  foreach ($child in $Snapshot | Where-Object { [int]$_.ParentProcessId -eq $ProcessId }) {
    Add-ProcessTreeIds -Ids $Ids -ProcessId ([int]$child.ProcessId) -Snapshot $Snapshot
  }
}

function Get-AmaProcessIds {
  $ids = New-Object 'System.Collections.Generic.HashSet[int]'

  $snapshot = @(Get-CimInstance Win32_Process)
  $rootLower = $root.ToLowerInvariant()

  foreach ($proc in $snapshot) {
    $cmd = $proc.CommandLine
    if (!$cmd) {
      continue
    }

    $cmdLower = $cmd.ToLowerInvariant()
    $isAmaProcess =
      $cmdLower.Contains('start-ama.bat') -or
      $cmdLower.Contains('scripts\keep-alive.mjs') -or
      $cmdLower.Contains('scripts/keep-alive.mjs') -or
      $cmdLower.Contains('server\dist\index.js') -or
      $cmdLower.Contains('server/dist/index.js')

    if ($isAmaProcess -and ($cmdLower.Contains($rootLower) -or $cmdLower.Contains('scripts\keep-alive.mjs') -or $cmdLower.Contains('server\dist\index.js'))) {
      Add-ProcessTreeIds -Ids $ids -ProcessId ([int]$proc.ProcessId) -Snapshot $snapshot
    }
  }

  try {
    $listeners = @(Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction Stop)
    foreach ($listener in $listeners) {
      Add-ProcessTreeIds -Ids $ids -ProcessId ([int]$listener.OwningProcess) -Snapshot $snapshot
    }
  } catch {
    # Get-NetTCPConnection is not available on very old Windows builds.
  }

  return @($ids | Where-Object { $_ -ne $PID })
}

function Stop-AmaServer {
  $ids = @(Get-AmaProcessIds)

  foreach ($id in $ids) {
    try {
      Stop-Process -Id $id -Force -ErrorAction Stop
    } catch {
      # The process may already be gone.
    }
  }
}

function Wait-AmaServer {
  param([int]$Seconds = 45)

  for ($i = 0; $i -lt $Seconds; $i++) {
    if (Test-AmaServer) {
      return $true
    }
    Start-Sleep -Seconds 1
  }

  return $false
}

function Wait-AmaServerStopped {
  param([int]$Seconds = 20)

  for ($i = 0; $i -lt $Seconds; $i++) {
    if (!(Test-AmaServer)) {
      return $true
    }
    Start-Sleep -Seconds 1
  }

  return $false
}

function Open-AmaSite {
  Start-Process $siteUrl
}

if ($SelfTest) {
  if (!(Test-Path -LiteralPath $serverBat)) {
    throw "Launcher file was not found: $serverBat"
  }
  Write-Output 'AMA launcher self-test passed'
  exit 0
}

if ($StopOnly) {
  Write-Output 'Stopping current AMA servers...'
  Stop-AmaServer

  if (Wait-AmaServerStopped -Seconds 20) {
    Write-Output 'AMA servers stopped.'
    exit 0
  }

  Write-Error 'The server is still responding on port 3001.'
  exit 1
}

if ($RestartNow) {
  Write-Output 'Stopping current AMA servers...'
  Stop-AmaServer

  if (!(Wait-AmaServerStopped -Seconds 20)) {
    Write-Error 'The old server is still responding on port 3001.'
    exit 1
  }

  Write-Output 'Building updated files and starting AMA servers...'
  Start-AmaServer | Out-Null

  if (Wait-AmaServer -Seconds 120) {
    Write-Output 'Updated AMA server is running.'
    if (!$NoOpen) {
      Open-AmaSite
    }
    exit 0
  }

  Write-Error 'The updated server did not become available in time.'
  exit 1
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'AMA Messenger'
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $true
$form.ClientSize = New-Object System.Drawing.Size(420, 310)
$form.BackColor = [System.Drawing.Color]::FromArgb(14, 22, 33)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'AMA Messenger'
$title.ForeColor = [System.Drawing.Color]::White
$title.Font = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
$title.AutoSize = $true
$title.Location = New-Object System.Drawing.Point(24, 24)
$form.Controls.Add($title)

$subtitle = New-Object System.Windows.Forms.Label
$subtitle.Text = 'Separate button to start servers and open the site.'
$subtitle.ForeColor = [System.Drawing.Color]::FromArgb(139, 155, 171)
$subtitle.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$subtitle.AutoSize = $true
$subtitle.Location = New-Object System.Drawing.Point(27, 66)
$form.Controls.Add($subtitle)

$status = New-Object System.Windows.Forms.Label
$status.Text = if (Test-AmaServer) { 'Server is already running' } else { 'Ready to start' }
$status.ForeColor = [System.Drawing.Color]::FromArgb(139, 155, 171)
$status.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$status.AutoSize = $true
$status.Location = New-Object System.Drawing.Point(28, 270)
$form.Controls.Add($status)

function Set-LauncherStatus {
  param([string]$Text)
  $status.Text = $Text
  $form.Refresh()
}

$startButton = New-Object System.Windows.Forms.Button
$startButton.Text = 'Start servers'
$startButton.Font = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
$startButton.ForeColor = [System.Drawing.Color]::White
$startButton.BackColor = [System.Drawing.Color]::FromArgb(42, 171, 238)
$startButton.FlatStyle = 'Flat'
$startButton.FlatAppearance.BorderSize = 0
$startButton.Size = New-Object System.Drawing.Size(360, 52)
$startButton.Location = New-Object System.Drawing.Point(30, 108)
$form.Controls.Add($startButton)

$restartButton = New-Object System.Windows.Forms.Button
$restartButton.Text = 'Restart + update'
$restartButton.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$restartButton.ForeColor = [System.Drawing.Color]::White
$restartButton.BackColor = [System.Drawing.Color]::FromArgb(35, 126, 179)
$restartButton.FlatStyle = 'Flat'
$restartButton.FlatAppearance.BorderSize = 0
$restartButton.Size = New-Object System.Drawing.Size(360, 46)
$restartButton.Location = New-Object System.Drawing.Point(30, 168)
$form.Controls.Add($restartButton)

$openButton = New-Object System.Windows.Forms.Button
$openButton.Text = 'Open site'
$openButton.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$openButton.ForeColor = [System.Drawing.Color]::White
$openButton.BackColor = [System.Drawing.Color]::FromArgb(30, 44, 58)
$openButton.FlatStyle = 'Flat'
$openButton.FlatAppearance.BorderSize = 0
$openButton.Size = New-Object System.Drawing.Size(170, 36)
$openButton.Location = New-Object System.Drawing.Point(30, 228)
$form.Controls.Add($openButton)

$exitButton = New-Object System.Windows.Forms.Button
$exitButton.Text = 'Close'
$exitButton.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$exitButton.ForeColor = [System.Drawing.Color]::White
$exitButton.BackColor = [System.Drawing.Color]::FromArgb(30, 44, 58)
$exitButton.FlatStyle = 'Flat'
$exitButton.FlatAppearance.BorderSize = 0
$exitButton.Size = New-Object System.Drawing.Size(170, 36)
$exitButton.Location = New-Object System.Drawing.Point(220, 228)
$form.Controls.Add($exitButton)

$startButton.Add_Click({
  $startButton.Enabled = $false
  $restartButton.Enabled = $false
  $openButton.Enabled = $false

  try {
    if (Test-AmaServer) {
      Set-LauncherStatus 'Server is already running. Opening site...'
      Open-AmaSite
      return
    }

    Set-LauncherStatus 'Starting servers...'
    $result = Start-AmaServer

    if ($result -eq 'already-running') {
      Set-LauncherStatus 'Server is already running. Opening site...'
      Open-AmaSite
      return
    }

    Set-LauncherStatus 'Waiting until the site is available...'
    if (Wait-AmaServer -Seconds 90) {
      Set-LauncherStatus 'Servers started. Opening site...'
      Open-AmaSite
    } else {
      Set-LauncherStatus 'Startup is still running. Check the server window.'
      [System.Windows.Forms.MessageBox]::Show(
        'The server is taking longer than usual to start. Check the AMA Messenger server window.',
        'AMA Messenger',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information
      ) | Out-Null
    }
  } catch {
    Set-LauncherStatus 'Startup error'
    [System.Windows.Forms.MessageBox]::Show(
      $_.Exception.Message,
      'AMA Messenger',
      [System.Windows.Forms.MessageBoxButtons]::OK,
      [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
  } finally {
    $startButton.Enabled = $true
    $restartButton.Enabled = $true
    $openButton.Enabled = $true
  }
})

$restartButton.Add_Click({
  $startButton.Enabled = $false
  $restartButton.Enabled = $false
  $openButton.Enabled = $false

  try {
    Set-LauncherStatus 'Stopping current servers...'
    Stop-AmaServer

    if (!(Wait-AmaServerStopped -Seconds 20)) {
      Set-LauncherStatus 'Could not stop the old server.'
      [System.Windows.Forms.MessageBox]::Show(
        'The old server is still responding on port 3001. Close the AMA server window and try again.',
        'AMA Messenger',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Warning
      ) | Out-Null
      return
    }

    Set-LauncherStatus 'Rebuilding files and starting servers...'
    Start-AmaServer | Out-Null

    Set-LauncherStatus 'Waiting for updated server...'
    if (Wait-AmaServer -Seconds 120) {
      Set-LauncherStatus 'Updated server is running. Opening site...'
      Open-AmaSite
    } else {
      Set-LauncherStatus 'Update is still building. Check the server window.'
      [System.Windows.Forms.MessageBox]::Show(
        'The update is taking longer than usual. Check the AMA Messenger server window.',
        'AMA Messenger',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information
      ) | Out-Null
    }
  } catch {
    Set-LauncherStatus 'Restart error'
    [System.Windows.Forms.MessageBox]::Show(
      $_.Exception.Message,
      'AMA Messenger',
      [System.Windows.Forms.MessageBoxButtons]::OK,
      [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
  } finally {
    $startButton.Enabled = $true
    $restartButton.Enabled = $true
    $openButton.Enabled = $true
  }
})

$openButton.Add_Click({
  if (Test-AmaServer) {
    Set-LauncherStatus 'Opening site...'
    Open-AmaSite
  } else {
    Set-LauncherStatus 'Server is not running yet'
    [System.Windows.Forms.MessageBox]::Show(
      'Click "Start servers" first.',
      'AMA Messenger',
      [System.Windows.Forms.MessageBoxButtons]::OK,
      [System.Windows.Forms.MessageBoxIcon]::Information
    ) | Out-Null
  }
})

$exitButton.Add_Click({
  $form.Close()
})

[void]$form.ShowDialog()
