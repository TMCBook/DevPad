@echo off
rem Starts the backend, the handwriting model and the app in Chrome. See app\tool\start.ps1.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\tool\start.ps1" %*
