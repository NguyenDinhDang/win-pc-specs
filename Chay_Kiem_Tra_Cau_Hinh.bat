@echo off
chcp 65001 >nul
title Kiem Tra Cau Hinh May Tinh (Khong can vao BIOS/CMOS)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-PCSpecs.ps1"
if errorlevel 1 (
    echo.
    echo [LOI] Khong chay duoc script PowerShell. Hay kiem tra file Get-PCSpecs.ps1 co nam cung thu muc khong.
    pause
)
