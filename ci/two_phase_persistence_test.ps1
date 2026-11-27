Param(
  [string]$BaseUrl = $(if ($env:BASE_URL) { $env:BASE_URL } else { "http://localhost:8000" })
)

# Endpoints (override via env vars if your API differs)
$HealthEndpoint    = $(if ($env:HEALTH_ENDPOINT) { $env:HEALTH_ENDPOINT } else { "/openapi.json" })
$CreateEndpoint    = $(if ($env:CREATE_ENDPOINT) { $env:CREATE_ENDPOINT } else { "/tasks" })
$GetEndpointPrefix = $(if ($env:GET_ENDPOINT_PREFIX) { $env:GET_ENDPOINT_PREFIX } else { "/tasks" })

# Test data
$TaskTitle = $(if ($env:TASK_TITLE) { $env:TASK_TITLE } else { "CI persistence task" })

# Timeouts / artifacts
$StartupTimeoutSeconds = $(if ($env:STARTUP_TIMEOUT_SECONDS) { [int]$env:STARTUP_TIMEOUT_SECONDS } else { 60 })
$ArtifactDir = $(if ($env:ARTIFACT_DIR) { $env:ARTIFACT_DIR } else { "artifacts" })

$TaskIdFile   = Join-Path $ArtifactDir "task_id.txt"
$PidFile      = Join-Path $ArtifactDir "server.pid"
$ServerLog    = Join-Path $ArtifactDir "server.log"
$ServerErrLog = Join-Path $ArtifactDir "server.err.log"

New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null

function Get-PortFromBaseUrl([string]$url) {
  return ([System.Uri]$url).Port
}

function Tail([string]$path, [int]$lines = 200) {
  if (Test-Path $path) { Get-Content $path -Tail $lines }
}

function Show-Logs {
  Write-Host ""
  Write-Host "--- server.log (tail 200) ---"
  Tail $ServerLog 200
  Write-Host ""
  Write-Host "--- server.err.log (tail 200) ---"
  Tail $ServerErrLog 200
  Write-Host ""
}

function Kill-ProcessOnPort([int]$port) {
  try {
    $conns = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    foreach ($c in $conns) {
      if ($c.OwningProcess -and $c.OwningProcess -ne 0) {
        Write-Host "Port $port is already in use."
        Write-Host "Killing process $($c.OwningProcess) listening on port $port"
        Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
      }
    }
  } catch {
    Write-Host "Get-NetTCPConnection not available; cannot auto-kill port process."
  }
}

function Wait-ForHttpReady([string]$url, [int]$timeoutSec) {
  $start = Get-Date
  while ($true) {
    try {
      # Using Invoke-RestMethod avoids the Invoke-WebRequest security prompt
      Invoke-RestMethod -Uri $url -Method GET -TimeoutSec 3 | Out-Null
      return
    } catch {
      # keep retrying
    }

    if (((Get-Date) - $start).TotalSeconds -gt $timeoutSec) {
      throw "Server did not become ready within $timeoutSec seconds. Readiness URL: $url"
    }

    Start-Sleep -Seconds 1
  }
}

function Start-Server {
  $port = Get-PortFromBaseUrl $BaseUrl
  $serverHost = "127.0.0.1"  # do NOT use $host / $Host

  if ($env:KILL_PORT_PROCESS -eq "true") {
    Kill-ProcessOnPort $port
    Start-Sleep -Seconds 1
  }

  $serverCmd = "python -m uvicorn server:app --host $serverHost --port $port"
  Write-Host "Starting server: $serverCmd"

  $proc = Start-Process -FilePath "powershell" -ArgumentList "-NoProfile","-Command",$serverCmd `
    -PassThru -RedirectStandardOutput $ServerLog -RedirectStandardError $ServerErrLog

  Set-Content -Path $PidFile -Value $proc.Id

  $readyUrl = "$BaseUrl$HealthEndpoint"
  Write-Host "Waiting for server readiness at $readyUrl ..."
  try {
    Wait-ForHttpReady -url $readyUrl -timeoutSec $StartupTimeoutSeconds
    Write-Host "Server is ready."
  } catch {
    Show-Logs
    throw
  }
}

function Stop-Server {
  if (Test-Path $PidFile) {
    $serverPid = [int](Get-Content $PidFile)   # do NOT use $pid / $PID
    Write-Host "Stopping server PID: $serverPid"
    try { Stop-Process -Id $serverPid -ErrorAction SilentlyContinue } catch { }
    Remove-Item $PidFile -ErrorAction SilentlyContinue
  }
}

function Create-Task-AndPersistId {
  Write-Host "Creating task with title: $TaskTitle"
  $body = @{ title = $TaskTitle } | ConvertTo-Json

  try {
    $resp = Invoke-RestMethod -Uri "$BaseUrl$CreateEndpoint" -Method POST -ContentType "application/json" -Body $body
  } catch {
    Show-Logs
    throw "Create task failed. Check that POST $CreateEndpoint exists and returns JSON."
  }

  if (-not $resp.id) {
    throw ("Create response did not contain 'id'. Response: " + ($resp | ConvertTo-Json -Depth 10))
  }

  Set-Content -Path $TaskIdFile -Value $resp.id
  Write-Host "Task ID written to $TaskIdFile"
}

function Verify-Task-Persisted {
  if (-not (Test-Path $TaskIdFile)) { throw "Task ID file not found: $TaskIdFile" }

  $taskId = (Get-Content $TaskIdFile).Trim()
  Write-Host "Verifying persisted task id: $taskId"

  try {
    $resp = Invoke-RestMethod -Uri "$BaseUrl$GetEndpointPrefix/$taskId" -Method GET
  } catch {
    Show-Logs
    throw "Get task failed. Check that GET $GetEndpointPrefix/{id} exists."
  }

  if ($resp.title -ne $TaskTitle) {
    throw ("Title mismatch. Expected '" + $TaskTitle + "' but got '" + $resp.title + "'.")
  }

  Write-Host "OK: persisted task found with expected title."
}

try {
  Write-Host "=== Phase 1: start -> create -> persist id ==="
  Start-Server
  Create-Task-AndPersistId
  Stop-Server

  Write-Host "=== Phase 2: restart -> read id -> GET -> validate ==="
  Start-Server
  Verify-Task-Persisted

  Write-Host "=== Two-phase persistence test completed successfully ==="
} finally {
  Stop-Server
}