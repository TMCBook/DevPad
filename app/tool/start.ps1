# Starts everything needed to try the app on this computer, then opens it in Chrome:
#   1. the backend (port 8000), with a local database and code running switched on
#   2. the handwriting model (port 8800), if ml/.venv exists (skip it with -NoHandwriting)
#   3. the app, in Chrome
# Press q in this window to stop; the backend and handwriting model stop with it. Their output goes to
# app/.local/backend.log and app/.local/handwriting.log.
#
# Run from the repo root:  .\start-app.cmd     (or: .\start-app.cmd -NoHandwriting)
#
# For this computer only: it signs in with a test token made from a random secret kept in app/.local/ (not in git).
# Never use this setup on a server other people can reach.
param([switch]$NoHandwriting)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$local = Join-Path $repo 'app\.local'
$backendPython = Join-Path $repo 'backend\.venv\Scripts\python.exe'
$mlPython = Join-Path $repo 'ml\.venv\Scripts\python.exe'

function Test-Port([int]$port) {
    $client = New-Object Net.Sockets.TcpClient
    try { $client.Connect('127.0.0.1', $port); return $true } catch { return $false } finally { $client.Dispose() }
}

if (-not (Test-Path $backendPython)) {
    Write-Host "The backend's Python environment is missing. Set it up once with:" -ForegroundColor Red
    Write-Host "  cd backend; python -m venv .venv; .venv\Scripts\pip install -r requirements.txt"
    exit 1
}
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Host 'Flutter is not installed (or not on PATH). See https://docs.flutter.dev/get-started/install/windows' -ForegroundColor Red
    exit 1
}

# A random secret for local sign-in, made once and kept in app/.local/ (ignored by git).
New-Item -ItemType Directory -Force $local | Out-Null
$secretFile = Join-Path $local 'secret.txt'
if (-not (Test-Path $secretFile)) {
    $bytes = New-Object byte[] 32
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    [IO.File]::WriteAllText($secretFile, (($bytes | ForEach-Object { $_.ToString('x2') }) -join ''))
}
$env:DEVPAD_LOCAL_SECRET = (Get-Content $secretFile -Raw).Trim()
$token = & $backendPython -c "import jwt, os, time; print(jwt.encode({'sub': 'local-tester', 'exp': int(time.time()) + 30 * 86400}, os.environ['DEVPAD_LOCAL_SECRET'], algorithm='HS256'))"
if ($LASTEXITCODE -ne 0 -or -not $token) { Write-Host "Couldn't make a test token." -ForegroundColor Red; exit 1 }

$started = @()
$backend = $null
try {
    # 1. Backend. Settings go to it through environment variables, which the new window inherits.
    if (Test-Port 8000) {
        Write-Host 'Something is already running on port 8000; using it as the backend.' -ForegroundColor Yellow
        Write-Host '(If sign-in fails, close it and run this again.)'
    } else {
        $env:JWT_SECRET = $env:DEVPAD_LOCAL_SECRET
        $env:DATABASE_URL = 'sqlite:///' + ((Join-Path $local 'devpad.db') -replace '\\', '/')
        $env:RUNNER_ENABLED = '1'
        if (-not $NoHandwriting) { $env:RECOGNIZER_URL = 'http://127.0.0.1:8800' }
        Write-Host 'Starting the backend on http://127.0.0.1:8000 ...'
        $backend = Start-Process $backendPython -ArgumentList '-m', 'uvicorn', 'app.main:app', '--host', '127.0.0.1', '--port', '8000' `
            -WorkingDirectory (Join-Path $repo 'backend') -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput (Join-Path $local 'backend-out.log') -RedirectStandardError (Join-Path $local 'backend.log')
        $started += $backend
        $waited = 0
        while (-not (Test-Port 8000)) {
            if ($backend.HasExited -or $waited -ge 30) {
                Write-Host "The backend didn't start. Its last lines (app/.local/backend.log):" -ForegroundColor Red
                Get-Content (Join-Path $local 'backend.log') -Tail 15 -ErrorAction SilentlyContinue
                exit 1
            }
            Start-Sleep -Seconds 1
            $waited++
        }
    }

    # 2. Handwriting model (optional).
    if (-not $NoHandwriting) {
        if (Test-Port 8800) {
            Write-Host 'The handwriting model is already running on port 8800.'
        } elseif (Test-Path $mlPython) {
            Write-Host 'Starting the handwriting model on http://127.0.0.1:8800 (it loads on the first Read) ...'
            $started += Start-Process $mlPython -ArgumentList 'serve.py' -WorkingDirectory (Join-Path $repo 'ml') `
                -WindowStyle Hidden -PassThru `
                -RedirectStandardOutput (Join-Path $local 'handwriting-out.log') -RedirectStandardError (Join-Path $local 'handwriting.log')
        } else {
            Write-Host 'No ml/.venv, so the DevPad handwriting reader is off (see ml/README.md to set it up).' -ForegroundColor Yellow
        }
    }

    # 3. The app.
    Write-Host 'Opening the app in Chrome (the first start takes a minute) ...' -ForegroundColor Green
    Push-Location (Join-Path $repo 'app')
    try {
        & flutter run -d chrome --web-port 8792 `
            --dart-define=DEVPAD_API_URL=http://127.0.0.1:8000 `
            "--dart-define=DEVPAD_DEV_TOKEN=$token"
    } finally {
        Pop-Location
    }
    if ($backend -and $backend.HasExited) {
        Write-Host 'Note: the backend had stopped. See app/.local/backend.log.' -ForegroundColor Yellow
    }
} finally {
    foreach ($p in $started) {
        if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    }
    Write-Host 'Stopped.'
}
